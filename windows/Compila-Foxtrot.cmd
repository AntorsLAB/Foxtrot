@echo off
setlocal
echo Foxtrot - Compilazione Windows x64
echo Richiede Flutter e Visual Studio gia installati.
echo Lo script usa un processo PowerShell dedicato; non modifica le policy del PC.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" %*
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" echo Compilazione non riuscita: controlla il messaggio precedente.
echo.
pause
exit /b %RESULT%
