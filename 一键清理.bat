@echo off
rem ==========================================================================
rem  Windows Cleanup Helper - launcher
rem  Pure ASCII on purpose: cmd.exe + PowerShell 5.1 mis-read UTF-8 without BOM.
rem  Logic lives in windows-cleanup.ps1 (junk) and system-tune.ps1 (maintenance).
rem ==========================================================================

setlocal EnableExtensions
set "APP=Windows Cleanup Helper"
set "BASE=%~dp0"
set "PS1=%BASE%windows-cleanup.ps1"
set "TUNE=%BASE%system-tune.ps1"
set "PYSCAN=%BASE%scan-drive.py"
set "ADMINLOG=%BASE%cleanup-admin.log"

rem ---- elevated re-entry point (this file relaunches itself with UAC) ----
if /i "%~1"=="admin-clean" goto :elevated_clean
if /i "%~1"=="admin-tune"  goto :elevated_tune

rem ---- sanity checks before anything else ----
if not exist "%PS1%" (
  echo [ERROR] windows-cleanup.ps1 is missing.
  echo         Keep this file next to windows-cleanup.ps1.
  pause
  exit /b 1
)
where powershell >nul 2>&1
if errorlevel 1 (
  echo [ERROR] PowerShell not found in PATH.
  pause
  exit /b 1
)
pushd "%BASE%" || (
  echo [ERROR] Cannot enter the script folder: %BASE%
  pause
  exit /b 1
)
title %APP%
mode con: cols=140 lines=42 >nul 2>&1

:menu
cls
set "ELEV=no"
net session >nul 2>&1 && set "ELEV=YES"
echo.
echo  ================================================================
echo    %APP%
echo    Machine: %COMPUTERNAME%        Elevated: %ELEV%
echo  ================================================================
echo.
echo    [1] Scan only .......... list junk, delete nothing
echo    [2] Quick clean ........ delete 100%% junk (SAFE)
echo    [3] Deep clean ......... SAFE + regenerable caches (ASK)
echo    [4] Admin deep clean ... also system caches  (UAC prompt)
echo    [5] Drive scan ......... read-only report, any drive
echo    [6] System tune ........ TRIM, component store, startup audit (UAC)
echo    [7] Health report ...... SSD SMART, filters, free space (read-only)
echo    [0] Exit
echo.
choice /c 12345670 /n /m "   Select 1-7 or 0: "
if errorlevel 8 goto :exit
if errorlevel 7 goto :health
if errorlevel 6 goto :tune
if errorlevel 5 goto :drivescan
if errorlevel 4 goto :admin
if errorlevel 3 goto :deep
if errorlevel 2 goto :quick
if errorlevel 1 goto :scan

:scan
cls
echo.
echo [Scan only] Nothing will be deleted.
echo.
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%PS1%" -Scan
echo.
pause
goto :menu

:quick
cls
echo.
echo [Quick clean] Deletes SAFE junk only: temp files, browser/Steam caches,
echo shader caches, logs, crash dumps, thumbnails. Nothing user-created.
echo.
choice /c yn /n /m "   Continue? [y/N] "
if errorlevel 3 goto :menu
if errorlevel 2 goto :menu
echo.
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%PS1%" -Clean
echo.
pause
goto :menu

:deep
cls
echo.
echo [Deep clean] SAFE + ASK items. ASK includes regenerable caches, package
echo caches, model weights and THE RECYCLE BIN OF EVERY DRIVE (permanent).
echo.
choice /c yn /n /m "   Continue? [y/N] "
if errorlevel 2 goto :menu
echo.
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%PS1%" -Clean -Yes
echo.
pause
goto :menu

:admin
cls
echo.
if /i "%ELEV%"=="YES" goto :admin_inline
echo [Admin deep clean] A UAC prompt will appear - click Yes.
echo The elevated window closes by itself; its result is shown here.
echo.
call :run_elevated admin-clean
if errorlevel 1 (
  echo.
  echo [ERROR] Elevation was cancelled or refused.
  echo Fallback: right-click this file and choose "Run as administrator".
  echo.
  pause
  goto :menu
)
call :show_admin_log
pause
goto :menu

:admin_inline
echo Already elevated - running in this window.
echo.
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%PS1%" -Clean -Yes
echo.
pause
goto :menu

:tune
cls
echo.
if not exist "%TUNE%" (
  echo [ERROR] system-tune.ps1 is missing.
  echo.
  pause
  goto :menu
)
if /i "%ELEV%"=="YES" goto :tune_inline
echo [System tune] TRIM, component-store cleanup, Windows temp, pagefile and
echo startup review. A UAC prompt will appear - click Yes.
echo.
call :run_elevated admin-tune
if errorlevel 1 (
  echo.
  echo [ERROR] Elevation was cancelled or refused.
  echo.
  pause
  goto :menu
)
call :show_admin_log
pause
goto :menu

:tune_inline
echo Already elevated - running in this window.
echo.
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%TUNE%" -Apply
echo.
pause
goto :menu

:health
cls
echo.
if not exist "%TUNE%" (
  echo [ERROR] system-tune.ps1 is missing.
  echo.
  pause
  goto :menu
)
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%TUNE%" -Report
echo.
pause
goto :menu

:drivescan
cls
echo.
echo [Drive scan] Read-only. Nothing is deleted.
set "DRIVE="
set /p "DRIVE=   Drive letter (C/D/E...), empty = both C and D: "
if not defined DRIVE goto :ds_both
set "DRIVE=%DRIVE:"=%"
set "DRIVE=%DRIVE:\=%"
set "DRIVE=%DRIVE:/=%"
set "DRIVE=%DRIVE: =%"
if not defined DRIVE goto :ds_both
set "DRIVE=%DRIVE:~0,1%"
set "DRIVE=%DRIVE:a=A%"
set "DRIVE=%DRIVE:b=B%"
set "DRIVE=%DRIVE:c=C%"
set "DRIVE=%DRIVE:d=D%"
set "DRIVE=%DRIVE:e=E%"
set "DRIVE=%DRIVE:f=F%"
set "DRIVE=%DRIVE:g=G%"
set "DRIVE=%DRIVE:h=H%"
if not exist "%DRIVE%:\" (
  echo.
  echo [ERROR] Drive %DRIVE%: does not exist.
  echo.
  pause
  goto :menu
)
call :run_scan "%DRIVE%:"
echo.
pause
goto :menu

:ds_both
call :run_scan "C:"
call :run_scan "D:"
echo.
pause
goto :menu

rem --------------------------------------------------------------------------
:run_scan
if not exist "%PYSCAN%" (
  echo [ERROR] scan-drive.py is missing.
  exit /b 1
)
python -c "import sys" >nul 2>&1
if errorlevel 1 (
  echo [ERROR] Python not found in PATH - run scan-drive.py manually.
  exit /b 1
)
echo.
python "%PYSCAN%" %~1 --min-mb 200
exit /b 0

rem Start an elevated copy of this script and wait for it to finish.
rem %~f0 is passed through an environment variable so quotes/spaces/Chinese
rem characters in the path never reach PowerShell's parser.
:run_elevated
set "CLEAN_BAT=%~f0"
if exist "%ADMINLOG%" del /f /q "%ADMINLOG%" >nul 2>&1
powershell -NoProfile -NoLogo -Command "try { $p = Start-Process -FilePath $env:CLEAN_BAT -ArgumentList '%~1' -Verb RunAs -Wait -PassThru; exit $p.ExitCode } catch { exit 1 }"
exit /b %ERRORLEVEL%

:show_admin_log
echo.
echo ----------------------------------------------------------------
if exist "%ADMINLOG%" (
  type "%ADMINLOG%"
) else (
  echo No log was written - the elevated run may have failed to start.
)
echo ----------------------------------------------------------------
exit /b 0

rem ---- code that only runs in the elevated instance ----
:elevated_clean
pushd "%BASE%"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%PS1%" -Clean -Yes > "%ADMINLOG%" 2>&1
set "RC=%ERRORLEVEL%"
echo. >> "%ADMINLOG%"
popd
endlocal & exit /b %RC%

:elevated_tune
pushd "%BASE%"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%TUNE%" -Apply > "%ADMINLOG%" 2>&1
set "RC=%ERRORLEVEL%"
echo. >> "%ADMINLOG%"
popd
endlocal & exit /b %RC%

:exit
popd
echo.
echo Bye.
endlocal
exit /b 0
