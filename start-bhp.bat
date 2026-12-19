@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul
color 0A
title [BHP-RUST] SECURE NODE LAUNCHER
cd /d "%~dp0"
cls

echo.
echo   +================================================================+
echo   ^|  ____  _   _ ____    _____ _   _  ____ ___ _   _ _____         ^|
echo   ^| ^| __ )^| ^| ^| ^|  _ \  ^| ____^| \ ^| ^|/ ___^|_ _^| \ ^| ^| ____^|        ^|
echo   ^| ^|  _ \^| ^|_^| ^| ^|_) ^| ^|  _^| ^|  \^| ^| ^|  _ ^| ^|^|  \^| ^|  _^|          ^|
echo   ^| ^| ^|_) ^|  _  ^|  __/  ^| ^|___^| ^|\  ^| ^|_^| ^|^| ^|^| ^|\  ^| ^|___         ^|
echo   ^| ^|____/^|_^| ^|_^|_^|     ^|_____^|_^| \_^|\____^|___^|_^| \_^|_____^|        ^|
echo   +================================================================+
echo   ^|  INSTALASI IT SIMRS  ::  RUST NATIVE WEB ENGINE  ::  v3.0.0    ^|
echo   +================================================================+
echo.

if not exist "target\release\baranghabispakai.exe" (
    echo   [BUILD] COMPILING RUST RELEASE BINARY...
    set "PATH=%PATH%;%USERPROFILE%\.cargo\bin"
    cargo build --release
    if errorlevel 1 (
        echo   [FAIL] BUILD ERROR. PRESS ANY KEY TO EXIT.
        pause >nul
        exit /b 1
    )
)

set "PORT_FILE=%~dp0storage\framework\active-port.txt"
set "ACTIVE_PORT=8765"

tasklist /FI "IMAGENAME eq baranghabispakai.exe" 2>nul | find /I "baranghabispakai.exe" >nul
if not errorlevel 1 (
    if exist "!PORT_FILE!" (
        set /p RAW_PORT=<"!PORT_FILE!"
        for /f "tokens=1" %%P in ("!RAW_PORT!") do set "ACTIVE_PORT=%%P"
    )
    echo   [OK] ACTIVE NODE DETECTED  ^>^>  http://localhost:!ACTIVE_PORT!/
    goto :open_browser
)

if exist "!PORT_FILE!" del /Q "!PORT_FILE!" >nul 2>&1

echo   [01] LOCKING LOOPBACK        ::  127.0.0.1 [STRICT]
echo   [02] ARMING CRYPTO SHIELD    ::  PBKDF2 + HMAC + CSP-NONCE
echo   [03] PRE-LOADING RAM CACHE   ::  BROTLI / GZIP / ETAG
echo   [04] SPAWNING DAEMON         ::  baranghabispakai.exe

wscript.exe //nologo "%~dp0start-bhp.vbs" --daemon

for /L %%i in (1,1,6) do (
    if exist "!PORT_FILE!" (
        set /p RAW_PORT=<"!PORT_FILE!"
        for /f "tokens=1" %%P in ("!RAW_PORT!") do set "ACTIVE_PORT=%%P"
        goto :node_ready
    )
    ping -n 1 -w 250 127.0.0.1 >nul
)

:node_ready
echo.
echo   [ONLINE] ACCESS NODE READY   ^>^>  http://localhost:!ACTIVE_PORT!/

:open_browser
echo   [LAUNCH] REDIRECTING TO BROWSER ^& CLOSING CONSOLE...
start "" "http://localhost:!ACTIVE_PORT!/"
timeout /t 1 /nobreak >nul
exit
