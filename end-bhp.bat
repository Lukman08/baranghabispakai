@echo off
chcp 65001 >nul
color 0A
title [BHP-RUST] NODE SHUTDOWN
cls

echo.
echo   +================================================================+
echo   ^|  BHP ENGINE  ::  SECURE SHUTDOWN SEQUENCE  ::  RUST v3.0.0     ^|
echo   +================================================================+
echo.
echo   [..] TERMINATING DAEMON :: baranghabispakai.exe
taskkill /F /IM baranghabispakai.exe >nul 2>&1
if %errorlevel%==0 (
    echo   [OK] NODE TERMINATED CLEANLY.
) else (
    echo   [--] NO ACTIVE NODE FOUND.
)
if exist "%~dp0storage\framework\active-port.txt" (
    del /Q "%~dp0storage\framework\active-port.txt" >nul 2>&1
    echo   [OK] CLEARED active-port.txt
)
echo   [DONE] CLOSING CONSOLE...
timeout /t 1 /nobreak >nul
exit
