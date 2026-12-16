FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py web.html ./
ENV GRABBER_WORK_DIR=/data
EXPOSE 8787
# Updates yt-dlp on every start so site support stays current
CMD pip install -q --no-cache-dir --upgrade "yt-dlp[default]" && uvicorn app:app --host 0.0.0.0 --port 8787
