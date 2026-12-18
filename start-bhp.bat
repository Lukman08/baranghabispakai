@echo off
setlocal
REM Jalankan server Pengendalian Barang Habis Pakai secara senyap tanpa jendela terminal.
start "" wscript.exe //nologo "%~dp0start-bhp.vbs"
endlocal
