@echo off

rem 65000: UTF-7
rem 65001: UTF-8 does not work on Win7
chcp 65000 > nul
title RCWM: Copy Structure

set "folder="
FOR /F "tokens=*" %%g IN ('powershell -NoProfile "$a='(default)'; if ( (Get-Item -Path Registry::HKCU\SOFTWARE\RCWM\rstrc).property -eq $a) { echo 0 } else { echo (Get-Item -Path Registry::HKCU\SOFTWARE\RCWM\rstrc).property }"') do (SET folder=%%g)

IF "%folder%" == "" set "folder=0"
IF "%folder%" == "0" (
echo Source folder not specified!
echo Right-Click and select 'Copy Structure'.
timeout /t 3 > nul
exit
) ELSE (
goto start )

:start

wmic process where name="cmd.exe" CALL setpriority 128 2>nul 1>nul
wmic process where name="conhost.exe" CALL setpriority 128 2>nul 1>nul

set "curdir=%cd%"

IF NOT EXIST "%folder%" (echo Source folder does not exist! && timeout /t 1 >nul && echo Exiting . . . && timeout /t 2 > nul && exit )
cd /d "%folder%"
for %%I in (.) do set fname=%%~nxI
cd /d "%curdir%"

IF EXIST "%fname%" (
goto :f1
) ELSE (
goto :f2
)

:f1
IF EXIST "%fname%\" (
echo Folder with the same name already exists: "%fname%"
goto :choice
) ELSE (
echo File with the same name already exists: "%fname%"
echo Cannot continue!
pause
exit
)

:f2
echo.
echo Copying . . .
echo.
md "%fname%"
rem /XD: when pasting inside the source folder, don't copy the copy itself - that never ends
robocopy "%folder%" "%fname%" /XF * /XD "%curdir%\%fname%" /E /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:16
reg delete "HKCU\SOFTWARE\RCWM\rstrc" /f >NUL
reg add "HKCU\SOFTWARE\RCWM\rstrc" /f >NUL
echo Finished!
timeout /t 1 1>NUL
exit

:choice
choice /C moc /M "Merge/Overwrite/Cancel?"
goto option%errorlevel%

:option1
echo.
echo Merging . . .
echo.
robocopy "%folder%" "%fname%" /XF * /XD "%curdir%\%fname%" /E /NP /NJH /NJS /NC /NS /XC /XN /XO /R:1 /W:1 /MT:16
reg delete "HKCU\SOFTWARE\RCWM\rstrc" /f >NUL
reg add "HKCU\SOFTWARE\RCWM\rstrc" /f >NUL
echo Finished!
timeout /t 1 1>NUL
exit

:option2
echo.
echo Overwriting . . .
echo.
robocopy "%folder%" "%fname%" /XF * /XD "%curdir%\%fname%" /E /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:16
reg delete "HKCU\SOFTWARE\RCWM\rstrc" /f >NUL
reg add "HKCU\SOFTWARE\RCWM\rstrc" /f >NUL
echo Finished!
timeout /t 1 1>NUL
exit

:option3
echo Exiting . . .
timeout /t 1 1>NUL
exit
