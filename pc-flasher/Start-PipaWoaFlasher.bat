@echo off
(NET FILE||(powershell -NoProfile -Command "Start-Process '%~f0' -Verb runAs" & EXIT /B))>NUL 2>&1
pushd "%~dp0" && cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0PipaWoaFlasher.ps1" %*
if errorlevel 1 pause
