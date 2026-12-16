"""
Grabber server — a small yt-dlp download API for the Grabber iPhone app.

Endpoints (all under /api, protected by X-API-Key when GRABBER_API_KEY is set):
  GET    /api/health              -> server + yt-dlp version
  POST   /api/info                -> title, thumbnail, available qualities
  POST   /api/jobs                -> start a download job, returns {id}
  GET    /api/jobs/{id}           -> job status / progress
  GET    /api/jobs/{id}/file      -> the finished file
  DELETE /api/jobs/{id}           -> remove job + file from the server
A tiny web page is served at / so you can also use it from any browser.
"""
from __future__ import annotations

import os
import shutil
import tempfile
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal, Optional

import yt_dlp
from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse, HTMLResponse
from pydantic import BaseModel

API_KEY = os.environ.get("GRABBER_API_KEY", "").strip()
WORK_DIR = Path(os.environ.get("GRABBER_WORK_DIR", Path(tempfile.gettempdir()) / "grabber"))
KEEP_MINUTES = int(os.environ.get("GRABBER_KEEP_MINUTES", "60"))
MAX_PARALLEL = int(os.environ.get("GRABBER_MAX_PARALLEL", "2"))
COOKIES_FILE = os.environ.get("GRABBER_COOKIES", "").strip()            # path to cookies.txt
COOKIES_BROWSER = os.environ.get("GRABBER_COOKIES_BROWSER", "").strip()  # e.g. firefox

WORK_DIR.mkdir(parents=True, exist_ok=True)
app = FastAPI(title="Grabber", version="1.0.0")
executor = ThreadPoolExecutor(max_workers=MAX_PARALLEL)


# ---------------------------------------------------------------- auth
def require_key(x_api_key: Optional[str] = Header(default=None)) -> None:
    if API_KEY and x_api_key != API_KEY:
        raise HTTPException(status_code=401, detail="Wrong or missing API key.")


# ---------------------------------------------------------------- yt-dlp options
def base_opts() -> dict:
    opts: dict = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "playlist_items": "1",
        "windowsfilenames": True,
        "socket_timeout": 30,
        "retries": 5,
        "concurrent_fragment_downloads": 4,
    }
    if COOKIES_FILE:
        opts["cookiefile"] = COOKIES_FILE
    if COOKIES_BROWSER:
        opts["cookiesfrombrowser"] = (COOKIES_BROWSER,)
    return opts


def first_entry(info: dict) -> dict:
    """Playlists / carousels: use the first item."""
    if info.get("_type") == "playlist" and info.get("entries"):
        entries = [e for e in info["entries"] if e]
        if entries:
            return entries[0]
    return info


def clean_error(err: Exception) -> str:
    msg = str(err).replace("ERROR: ", "").strip()
    # strip yt-dlp's ANSI colour codes
    for code in ("\x1b[0;31m", "\x1b[0m", "\x1b[0;33m"):
        msg = msg.replace(code, "")
    return msg[:500] or "Download failed."


# ---------------------------------------------------------------- models
class InfoRequest(BaseModel):
    url: str


class JobRequest(BaseModel):
    url: str
    mode: Literal["video", "audio"] = "video"
    quality: str = "best"                # "best" or a height like "1080"
    audio_format: Literal["mp3", "m4a"] = "mp3"
    compat: bool = True                  # prefer H.264/AAC so iPhone Photos accepts it


@dataclass
class Job:
    id: str
    req: JobRequest
    dir: Path
    status: str = "queued"               # queued | downloading | processing | done | error
    progress: Optional[float] = None
    speed: Optional[float] = None
    eta: Optional[int] = None
    title: Optional[str] = None
    filename: Optional[str] = None
    filesize: Optional[int] = None
    error: Optional[str] = None
    created: float = field(default_factory=time.time)
    path: Optional[Path] = None

    def public(self) -> dict:
        return {
            "id": self.id, "status": self.status, "progress": self.progress,
            "speed": self.speed, "eta": self.eta, "title": self.title,
            "filename": self.filename, "filesize": self.filesize, "error": self.error,
        }


jobs: dict[str, Job] = {}
jobs_lock = threading.Lock()


# ---------------------------------------------------------------- download worker
def build_opts(job: Job) -> dict:
    req = job.req
    opts = base_opts()
    opts["outtmpl"] = str(job.dir / "%(title).80B [%(id)s].%(ext)s")

    if req.mode == "audio":
        opts["format"] = "bestaudio/best"
        opts["postprocessors"] = [
            {"key": "FFmpegExtractAudio", "preferredcodec": req.audio_format,
             "preferredquality": "192" if req.audio_format == "mp3" else "0"},
            {"key": "FFmpegMetadata"},
        ]
    else:
        h = req.quality if req.quality.isdigit() else None
        if h:
            opts["format"] = f"bv*[height<={h}]+ba/b[height<={h}]/bv*+ba/b"
        else:
            opts["format"] = "bv*+ba/b"
        if req.compat:
            # H.264 + AAC plays everywhere and can be saved to the iPhone Photos app
            opts["format_sort"] = ["vcodec:h264", "res", "acodec:aac"]
        opts["merge_output_format"] = "mp4"
        opts["postprocessors"] = [{"key": "FFmpegMetadata"}]

    def on_progress(d: dict) -> None:
        if d.get("status") == "downloading":
            total = d.get("total_bytes") or d.get("total_bytes_estimate")
            job.status = "downloading"
            job.progress = (d.get("downloaded_bytes", 0) / total) if total else None
            job.speed = d.get("speed")
            job.eta = d.get("eta")
        elif d.get("status") == "finished":
            job.status = "processing"
            job.progress = None

    def on_post(d: dict) -> None:
        if d.get("status") == "started":
            job.status = "processing"
            job.progress = None

    opts["progress_hooks"] = [on_progress]
    opts["postprocessor_hooks"] = [on_post]
    return opts


def run_job(job: Job) -> None:
    try:
        job.status = "downloading"
        with yt_dlp.YoutubeDL(build_opts(job)) as ydl:
            info = first_entry(ydl.extract_info(job.req.url, download=True))
            job.title = info.get("title")
        files = [p for p in job.dir.iterdir()
                 if p.is_file() and not p.name.endswith((".part", ".ytdl", ".temp"))]
        if not files:
            raise RuntimeError("Nothing was downloaded.")
        best = max(files, key=lambda p: p.stat().st_size)
        job.path = best
        job.filename = best.name
        job.filesize = best.stat().st_size
        job.progress = 1.0
        job.status = "done"
    except Exception as e:  # noqa: BLE001
        job.status = "error"
        job.error = clean_error(e)


def cleanup_loop() -> None:
    while True:
        time.sleep(300)
        cutoff = time.time() - KEEP_MINUTES * 60
        with jobs_lock:
            old = [j for j in jobs.values() if j.created < cutoff and j.status in ("done", "error")]
            for j in old:
                jobs.pop(j.id, None)
        for j in old:
            shutil.rmtree(j.dir, ignore_errors=True)


threading.Thread(target=cleanup_loop, daemon=True).start()


# ---------------------------------------------------------------- routes
@app.get("/api/health", dependencies=[Depends(require_key)])
def health() -> dict:
    return {
        "ok": True,
        "ytdlp_version": yt_dlp.version.__version__,
        "ffmpeg": shutil.which("ffmpeg") is not None,
    }


@app.post("/api/info", dependencies=[Depends(require_key)])
async def info(body: InfoRequest) -> dict:
    url = body.url.strip()
    if not url.lower().startswith(("http://", "https://")):
        raise HTTPException(400, "That doesn't look like a link.")

    def extract() -> dict:
        with yt_dlp.YoutubeDL({**base_opts(), "skip_download": True}) as ydl:
            return first_entry(ydl.extract_info(url, download=False))

    try:
        data = await run_in_threadpool(extract)
    except Exception as e:  # noqa: BLE001
        raise HTTPException(422, clean_error(e))

    heights = sorted(
        {f["height"] for f in data.get("formats") or []
         if f.get("height") and f.get("vcodec") not in (None, "none")},
        reverse=True,
    )
    return {
        "title": data.get("title") or "Untitled",
        "uploader": data.get("uploader") or data.get("channel"),
        "duration": data.get("duration"),
        "thumbnail": data.get("thumbnail"),
        "extractor": data.get("extractor_key") or data.get("extractor"),
        "heights": heights,
        "has_video": bool(heights) or data.get("vcodec") not in (None, "none"),
    }


@app.post("/api/jobs", dependencies=[Depends(require_key)])
def create_job(body: JobRequest) -> dict:
    body.url = body.url.strip()
    if not body.url.lower().startswith(("http://", "https://")):
        raise HTTPException(400, "That doesn't look like a link.")
    job_id = uuid.uuid4().hex[:12]
    job_dir = WORK_DIR / job_id
    job_dir.mkdir(parents=True, exist_ok=True)
    job = Job(id=job_id, req=body, dir=job_dir)
    with jobs_lock:
        jobs[job_id] = job
    executor.submit(run_job, job)
    return job.public()


def get_job(job_id: str) -> Job:
    job = jobs.get(job_id)
    if not job:
        raise HTTPException(404, "Job not found (it may have expired).")
    return job


@app.get("/api/jobs/{job_id}", dependencies=[Depends(require_key)])
def job_status(job_id: str) -> dict:
    return get_job(job_id).public()


@app.get("/api/jobs/{job_id}/file", dependencies=[Depends(require_key)])
def job_file(job_id: str) -> FileResponse:
    job = get_job(job_id)
    if job.status != "done" or not job.path or not job.path.exists():
        raise HTTPException(409, "File is not ready yet.")
    return FileResponse(job.path, filename=job.filename, media_type="application/octet-stream")


@app.delete("/api/jobs/{job_id}", dependencies=[Depends(require_key)])
def delete_job(job_id: str) -> dict:
    with jobs_lock:
        job = jobs.pop(job_id, None)
    if job:
        shutil.rmtree(job.dir, ignore_errors=True)
    return {"ok": True}


@app.get("/", response_class=HTMLResponse)
def index() -> str:
    return (Path(__file__).parent / "web.html").read_text(encoding="utf-8")
