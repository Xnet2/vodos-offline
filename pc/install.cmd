@echo off
chcp 65001 >nul
rem מתקין את "VODOS לנגן": מעתיק את התוכנה ל-%LOCALAPPDATA%\VODOS-M36\app
rem ומוסיף אותה להפעלה האוטומטית של Windows (רצה ברקע, בלי חלון).
set "DEST=%LOCALAPPDATA%\VODOS-M36\app"
rem עדכון: עוצרים את הגרסה שכבר רצה ברקע, כדי שלא ירוצו שתיים
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { ($_.Name -eq 'node.exe' -and $_.CommandLine -like '*VODOS*\app\sync.mjs*') -or ($_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*VODOS*\app\mtp.ps1*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }" >nul 2>&1
mkdir "%DEST%" 2>nul
set "SRC=%~dp0"
rem הפעלה ישר מתוך ה-zip (בלי "חלץ הכל") — Windows מחלץ רק את הקובץ הזה, בלי sync.mjs. אז מורידים את התוכנה מגיטהאב
if not exist "%SRC%sync.mjs" (
  echo מוריד את התוכנה...
  set "SRC=%TEMP%\VODOS-PC\"
  mkdir "%TEMP%\VODOS-PC" 2>nul
  curl.exe -sfL -o "%TEMP%\VODOS-PC\sync.mjs" https://raw.githubusercontent.com/Xnet2/vodos-offline/main/pc/sync.mjs
  curl.exe -sfL -o "%TEMP%\VODOS-PC\mtp.ps1" https://raw.githubusercontent.com/Xnet2/vodos-offline/main/pc/mtp.ps1
  curl.exe -sfL -o "%TEMP%\VODOS-PC\status.html" https://raw.githubusercontent.com/Xnet2/vodos-offline/main/pc/status.html
  curl.exe -sfL -o "%TEMP%\VODOS-PC\logo.gif" https://raw.githubusercontent.com/Xnet2/vodos-offline/main/pc/logo.gif
)
if not exist "%SRC%sync.mjs" (
  echo.
  echo לא נמצאו קבצי התוכנה. לחצו לחיצה ימנית על VODOS-PC.zip, בחרו "חלץ הכל",
  echo ואז הריצו את install.cmd מהתיקייה שנוצרה.
  pause
  exit /b 1
)
copy /y "%SRC%sync.mjs" "%DEST%\" >nul || (echo לא הצלחתי להעתיק את sync.mjs & pause & exit /b 1)
copy /y "%SRC%mtp.ps1" "%DEST%\" >nul || (echo לא הצלחתי להעתיק את mtp.ps1 & pause & exit /b 1)
copy /y "%SRC%status.html" "%DEST%\" >nul 2>&1
copy /y "%SRC%logo.gif" "%DEST%\" >nul 2>&1
for /f "delims=" %%n in ('where node 2^>nul') do set "NODE=%%n" & goto found
rem אין Node.js — מתקינים אותו (התוכנה כתובה ב-Node)
echo מתקין Node.js...
rem --source winget: בלי חנות מיקרוסופט, שנכשלת מאחורי סינון (NetFree) ואז winget לא מתקין כלום
winget install -e --id OpenJS.NodeJS.LTS --source winget --accept-source-agreements --accept-package-agreements
set "NODE=%ProgramFiles%\nodejs\node.exe"
if exist "%NODE%" goto found
rem גם winget לא הצליח — מורידים את node.exe לבד לתיקיית התוכנה (בלי התקנה)
echo מוריד את Node.js...
curl.exe -sfL -o "%DEST%\node.exe" https://nodejs.org/dist/v22.12.0/win-x64/node.exe
set "NODE=%DEST%\node.exe"
if not exist "%NODE%" echo לא הצלחתי להתקין את Node.js. התקינו אותו מ-nodejs.org והריצו שוב. & pause & exit /b 1
:found
rem בקובץ ה-VBS רק נתיבים קצרים (באנגלית) — הוא לא קורא עברית
for %%i in ("%DEST%\sync.mjs") do set "SSYNC=%%~si"
for %%i in ("%NODE%") do set "SNODE=%%~si"
set "VBS=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\VODOS-M36.vbs"
> "%VBS%" echo CreateObject("WScript.Shell").Run """%SNODE%"" ""%SSYNC%""", 0, False
wscript "%VBS%"
rem קיצור "VODOS" על שולחן העבודה — חלון המצב (מה קורה עכשיו, הנגן, היומן)
powershell -NoProfile -Command "$d=[Environment]::GetFolderPath('Desktop'); Set-Content -Path (Join-Path $d 'VODOS.url') -Value '[InternetShortcut]','URL=http://127.0.0.1:47800/' -Encoding ASCII" >nul 2>&1
echo הותקן. התוכנה רצה עכשיו ברקע, ותופעל אוטומטית בכל הפעלה של המחשב.
echo חלון המצב נפתח עכשיו בדפדפן. אפשר לפתוח אותו שוב מהקיצור VODOS על שולחן העבודה.
timeout /t 4 >nul
start "" http://127.0.0.1:47800/
