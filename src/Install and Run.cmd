@echo off
rem Laptop Helper Toolkit: a double click installs or updates the utility (asks for admin rights)
rem or, when it is already installed, starts it.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Laptop-Helper-Toolkit.ps1" -Launch
if errorlevel 1 pause
