@echo off
rem RMLab Wiederherstellung - Starter (Doppelklick)
rem Startet die Oberflaeche. Es wird nichts installiert und nichts gespeichert.
cd /d "%~dp0"
if not exist "bin\restic.exe" goto fehlt
if not exist "bin\rclone.exe" goto fehlt
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0RMLab-Wiederherstellung.ps1"
exit /b 0
:fehlt
echo.
echo Es fehlen Programmteile im Ordner "bin".
echo Bitte das ZIP zuerst vollstaendig entpacken:
echo Rechtsklick auf die ZIP-Datei, dann "Alle extrahieren".
echo Danach diese Datei im entpackten Ordner erneut starten.
echo.
pause
exit /b 1
