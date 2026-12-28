@echo off
rem in %%1 cmd has already replaced names like %%USERNAME%%, only the original command line still has the real folder
set "dir=%~1"
set "line=%cmdcmdline:*rcp.cmd" "=%"
for /f delims^=^" %%d in ("%line%") do if exist "%%d\" set "dir=%%d"
reg add HKCU\SOFTWARE\RCWM /v dir /t REG_MULTI_SZ /f /d "%dir%" 1>NUL
powershell.exe C:\Windows\System32\rcp.lnk %2 %3