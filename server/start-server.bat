@echo off
REM Grabber server for Windows. Double-click to run.
cd /d "%~dp0"

where python >nul 2>nul || (
  echo Python not found. Install it with:  winget install Python.Python.3.12
  pause & exit /b 1
)
where ffmpeg >nul 2>nul || (
  echo ffmpeg not found. Install it with:  winget install Gyan.FFmpeg
  echo Then close this window and run start-server.bat again.
  pause & exit /b 1
)

if not exist .venv (
  echo Creating virtual environment...
  python -m venv .venv
)
call .venv\Scripts\activate.bat

echo Installing / updating yt-dlp and server packages...
python -m pip install -q --upgrade pip
python -m pip install -q --upgrade -r requirements.txt

REM Optional: set a password so only your app can use the server
REM set GRABBER_API_KEY=change-me
REM Optional: use Firefox cookies for Instagram / private videos
REM set GRABBER_COOKIES_BROWSER=firefox

echo.
echo Your PC's addresses (use one of these in the app, with :8787 at the end):
for /f "tokens=2 delims=:" %%a in ('ipconfig ^| findstr /c:"IPv4"') do for /f "tokens=*" %%b in ("%%a") do echo    http://%%b:8787
echo.
python -m uvicorn app:app --host 0.0.0.0 --port 8787
pause
