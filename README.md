# Grabber

Download video or audio from YouTube, TikTok, Instagram, X/Twitter, Facebook, Reddit, SoundCloud, Twitch, Vimeo
and ~1,800 other sites onto your iPhone. It's a self-hosted alternative to Publer's downloader.

```
iPhone app (SideStore .ipa)  ──link──▶  Grabber server on your PC (yt-dlp + ffmpeg)
                             ◀──file──
```

The phone can't run yt-dlp itself, so the PC does the downloading and sends the finished file to the app.
This also works when your PC is somewhere else, through Tailscale.

---

## 1 · Start the server (Windows PC)

1. Install the two requirements (once). Run them in PowerShell:
   ```
   winget install Python.Python.3.12
   winget install Gyan.FFmpeg
   ```
   Close and reopen the terminal after that.
2. Double-click **`server/start-server.bat`**.
   * The first start installs everything. After that, every start updates yt-dlp, which keeps sites working.
   * When Windows Firewall asks, allow **Private networks**.
   * It prints your PC's address, for example `http://192.168.1.20:8787`.
3. Optional test: open that address in Safari on your phone. A simple web downloader works there too.

**Docker instead:** in `server/`, run `docker compose up -d --build`.

### Optional server settings
Edit `start-server.bat` (remove the `REM`) or `docker-compose.yml`:

| Variable | What it does |
|---|---|
| `GRABBER_API_KEY` | Password. If you set it, put the same key in the app's Settings. **Do this before exposing the server outside your home network.** |
| `GRABBER_COOKIES_BROWSER=firefox` | Uses your Firefox login cookies for Instagram stories, private, or age-restricted videos. (Chrome cookies are locked on Windows, so use Firefox.) |
| `GRABBER_COOKIES` | Path to a `cookies.txt` file, if you'd rather export cookies yourself |
| `GRABBER_KEEP_MINUTES` | How long finished files stay on the PC (default 60) |
| `GRABBER_MAX_PARALLEL` | Number of downloads that can run at the same time (default 2) |

## 2 · Build the .ipa (no Mac needed)

GitHub builds it for free on a Mac machine:

1. Create a new repo on GitHub, for example `zadwen/grabber`. Upload **everything** in this folder,
   including the hidden `.github` folder. (Easiest from your PC: `git init`, `git add .`,
   `git commit -m init`, then push.)
2. The **Actions** tab starts **Build IPA** automatically (takes about 5 min). Open the finished run,
   then download the **Grabber-ipa** artifact and unzip it to get `Grabber.ipa`.
3. Optional: push a tag (`git tag v1.0.0 && git push --tags`). The `.ipa` then also gets attached to a
   GitHub Release, which is easier to download straight on your phone.

## 3 · Install with SideStore

SideStore → **My Apps** → **+** → pick `Grabber.ipa`. SideStore signs the app with your Apple ID.

## 4 · Use it

1. Open Grabber → **Settings**. Enter the server address (e.g. `192.168.1.20:8787`), then tap **Test connection**.
2. In **Download**, tap **Paste** (or paste a link). Optionally tap **Get info** to see the title and qualities.
   Then pick Video/Audio and the quality, and tap **Download**.
3. When it's done, use **Save to Photos** or **Share**. Every file also stays in the **Library** tab and in
   **Files › On My iPhone › Grabber**.

### Download straight from any app's Share button
Make a Shortcut:
* Shortcuts app → **+** → tap the ⓘ → turn on **Show in Share Sheet** → set it to receive **URLs**.
* Add the action **Open URLs** with the URL `grabber://download?url=` followed by **Shortcut Input**.

After that, share any TikTok/Instagram/YouTube link and pick the Shortcut. Grabber opens with the link already filled in.

### Away from home
Install **Tailscale** on both the PC and the iPhone (free). In Settings, use the PC's Tailscale address
(`100.x.x.x:8787`). This way you don't have to open any ports on your router.

---

## Notes
* **iPhone-compatible** (on by default) picks H.264/AAC MP4, which plays everywhere and saves to Photos.
  With it on, YouTube tops out around 1080p. Turn it off for 4K or higher (VP9/AV1). Those files play in the
  app and in Files, but Photos may refuse them.
* For posts with several videos or photos (Instagram carousels, playlists), the first item is downloaded.
* Keep the app open while the file transfers to the phone. iOS pauses apps in the background after about 30 seconds.
* If a site suddenly breaks, restart the server. That updates yt-dlp, and fixes usually ship within days.
* Download only content that's yours or that you have permission to save. Respect each platform's terms.

## Project layout
```
server/   app.py (FastAPI + yt-dlp), web.html, start-server.bat, Dockerfile, docker-compose.yml
ios/      SwiftUI app (iOS 16+), project.yml for XcodeGen
.github/  workflow that builds the unsigned .ipa
```
