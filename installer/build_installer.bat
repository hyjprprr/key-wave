@echo off
setlocal
set MINGW=D:\tools\cangjie\mingw\llvm-mingw-20260602-ucrt-x86_64
set CANGJIE_HOME=D:\tools\cangjie
set PATH=%CANGJIE_HOME%\bin;%CANGJIE_HOME%\tools\bin;%CANGJIE_HOME%\tools\lib;%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative;%MINGW%\bin;%PATH%

cd /d "%~dp0"
taskkill /IM main.exe /F >nul 2>&1
taskkill /IM keywave.exe /F >nul 2>&1

call "%~dp0..\pack.bat"
if errorlevel 1 exit /b 1

"%MINGW%\bin\windres.exe" -i installer.rc -o installer_res.o
if errorlevel 1 exit /b 1
cjpm build
if errorlevel 1 exit /b 1

if not exist "..\dist\setup" mkdir "..\dist\setup"
copy /y "target\release\bin\main.exe" "..\dist\setup\KeyWaveSetupCj.exe" >nul
copy /y "%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative\libcangjie-runtime.dll" "..\dist\setup\libcangjie-runtime.dll" >nul
copy /y "%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative\libboundscheck.dll" "..\dist\setup\libboundscheck.dll" >nul

"%MINGW%\bin\windres.exe" -i bootstrap.rc -o bootstrap_res.o
if errorlevel 1 exit /b 1
"%MINGW%\bin\clang++.exe" -std=c++17 -O2 -fstack-protector-strong -static -municode -mwindows -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNTDDI_VERSION=0x0A000000 bootstrap.cpp bootstrap_res.o -o "..\dist\KeyWaveSetup.exe" -luser32
if errorlevel 1 exit /b 1

echo Installer OK: dist\KeyWaveSetup.exe
