@echo off
rem Start a local test server from the source tree; the room key is made on first use and copied.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\dev.ps1" server %*
if errorlevel 1 pause
