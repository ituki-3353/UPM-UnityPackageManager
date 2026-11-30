@echo off
cd /d "%~dp0."
where ruby >nul 2>&1
if errorlevel 1 (
  echo Ruby not found. Install Ruby and add it to PATH.
  pause
  exit /b 1
)
where node >nul 2>&1
if errorlevel 1 (
  echo Node.js not found. Install Node.js 18+.
  pause
  exit /b 1
)
ruby -e "require 'sqlite3'" >nul 2>&1
if errorlevel 1 call gem install sqlite3
if not exist node_modules call npm install
if not exist node_modules\electron\path.txt node node_modules\electron\install.js
call npm start
