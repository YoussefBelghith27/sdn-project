@echo off
rem Wrapper so that "sdn <command>" works from cmd or PowerShell without changing the execution policy
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\sdn-cli.ps1" %*
exit /b %ERRORLEVEL%
