@echo off
setlocal EnableExtensions DisableDelayedExpansion
title StrawLabs - GitHub deployment upload
for %%I in ("%~dp0.") do set "SOURCE=%%~fI"
set "REPO=https://github.com/abdullahcyberx/strawlabs.tech.git"
set "FILES=wrangler.jsonc DEPLOY_CLOUDFLARE.md deploy/cloudflare/worker.mjs deploy/cloudflare/worker.test.mjs deploy/cloudflare/origin.env.example deploy/cloudflare/start-origin.ps1 apps/api/src/app.ts apps/api/src/config/env.ts apps/api/src/config/logger.ts PUSH_TO_GITHUB.bat"

echo ============================================================
echo   StrawLabs - Upload Cloudflare deployment files to main
echo ============================================================
where git >nul 2>&1
if errorlevel 1 (
    echo Git is missing. Install Git for Windows: https://git-scm.com/download/win
    goto :fail
)
for %%F in (%FILES%) do (
    call :check_file "%%F"
    if errorlevel 1 goto :fail
)

set "TARGET=%SOURCE%"
if exist "%SOURCE%\.git" goto :check_repo
rem Use a fresh clone so a failed earlier copy cannot block this upload.
:choose_target
for %%I in ("%SOURCE%\..\strawlabs-github-fixed-%RANDOM%-%RANDOM%") do set "TARGET=%%~fI"
if exist "%TARGET%" goto :choose_target
if /i "%TARGET%"=="%SOURCE%" (
    echo Extract the package into a different folder and run it again.
    goto :fail
)
if exist "%TARGET%\.git" goto :check_repo
if exist "%TARGET%" (
    echo The target folder already exists but is not a Git clone:
    echo "%TARGET%"
    echo Rename that folder and run this script again.
    goto :fail
)
echo Cloning your GitHub repository...
git clone --branch main --single-branch "%REPO%" "%TARGET%"
if errorlevel 1 goto :fail

:check_repo
cd /d "%TARGET%"
if errorlevel 1 goto :fail
set "REMOTE="
for /f "delims=" %%R in ('git remote get-url origin 2^>nul') do set "REMOTE=%%R"
if /i "%REMOTE%"=="%REPO%" goto :check_push_remote
if /i "%REMOTE%"=="https://github.com/abdullahcyberx/strawlabs.tech" goto :check_push_remote
if /i "%REMOTE%"=="git@github.com:abdullahcyberx/strawlabs.tech.git" goto :check_push_remote
echo Wrong Git remote. Expected your StrawLabs repository.
echo No changes were pushed.
goto :fail

:check_push_remote
set "PUSHREMOTE="
for /f "delims=" %%R in ('git remote get-url --push origin 2^>nul') do set "PUSHREMOTE=%%R"
if /i "%PUSHREMOTE%"=="%REPO%" goto :check_branch
if /i "%PUSHREMOTE%"=="https://github.com/abdullahcyberx/strawlabs.tech" goto :check_branch
if /i "%PUSHREMOTE%"=="git@github.com:abdullahcyberx/strawlabs.tech.git" goto :check_branch
echo Unexpected push URL. No changes were pushed.
goto :fail

:check_branch
set "BRANCH="
for /f "delims=" %%B in ('git branch --show-current') do set "BRANCH=%%B"
if not "%BRANCH%"=="main" (
    echo Switch to the main branch first. No branch was changed by this script.
    goto :fail
)
git diff --cached --quiet
if errorlevel 1 (
    echo Existing staged changes detected. Commit or unstage them manually first.
    goto :fail
)
echo Checking the latest GitHub main branch...
git fetch origin main
if errorlevel 1 goto :fail
if /i "%SOURCE%"=="%TARGET%" goto :check_history
rem Do not overwrite local edits in a previously created clone.
set "DIRTY="
for /f "delims=" %%S in ('git status --porcelain') do set "DIRTY=1"
if defined DIRTY (
    echo The target clone has local changes. Review them before running again.
    goto :fail
)
git merge --ff-only origin/main
if errorlevel 1 goto :fail

:check_history
git merge-base --is-ancestor origin/main HEAD
if errorlevel 1 (
    echo Local main is behind or diverged from GitHub. Merge the latest changes manually first.
    goto :fail
)
if /i "%SOURCE%"=="%TARGET%" goto :stage_files
echo Copying deployment files into the Git clone...
for %%F in (%FILES%) do (
    call :copy_file "%%F"
    if errorlevel 1 goto :fail
)

:stage_files
git add -- %FILES%
if errorlevel 1 goto :fail
git diff --cached --quiet
if not errorlevel 1 goto :push_files
echo Creating deployment commit...
git commit -m "Add StrawLabs Cloudflare deployment"
if errorlevel 1 goto :fail

:push_files
echo Pushing main to GitHub. Sign in to GitHub if prompted.
git push origin main
if errorlevel 1 goto :fail
echo.
echo SUCCESS: Git push completed.
echo Repository: %REPO%
echo Local clone: "%TARGET%"
echo Cloudflare can now build from main if Git integration is connected.
echo This does not start the Node backend or Cloudflare Tunnel.
pause
exit /b 0

:check_file
set "REL=%~1"
set "REL=%REL:/=\%"
if exist "%SOURCE%\%REL%" exit /b 0
echo Missing package file: "%SOURCE%\%REL%"
exit /b 1

:copy_file
set "REL=%~1"
set "REL=%REL:/=\%"
echo   Copying "%REL%"
for %%D in ("%TARGET%\%REL%") do set "DESTDIR=%%~dpD"
if not exist "%DESTDIR%." (
    mkdir "%DESTDIR%."
    if errorlevel 1 exit /b 1
)
copy /b /y "%SOURCE%\%REL%" "%TARGET%\%REL%" >nul
if errorlevel 1 (
    echo Copy failed: "%SOURCE%\%REL%" to "%TARGET%\%REL%"
    exit /b 1
)
fc /b "%SOURCE%\%REL%" "%TARGET%\%REL%" >nul
if errorlevel 1 (
    echo File verification failed: "%REL%"
    exit /b 1
)
exit /b 0

:fail
echo.
echo Upload stopped. Review the message above. No force push or reset was attempted.
echo If a commit was already created, it remains in the local Git clone.
if defined TARGET echo Local clone: "%TARGET%"
pause
exit /b 1
