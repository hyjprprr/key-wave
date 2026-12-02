@echo off
setlocal
set MINGW=D:\tools\cangjie\mingw\llvm-mingw-20260602-ucrt-x86_64
set CANGJIE_HOME=D:\tools\cangjie
set PATH=%CANGJIE_HOME%\bin;%CANGJIE_HOME%\tools\bin;%CANGJIE_HOME%\tools\lib;%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative;%MINGW%\bin;%PATH%

cd /d "%~dp0"

rem Stop a running KeyWave so pack.bat can replace dist\keywave.exe.
taskkill /IM keywave.exe /F >nul 2>&1

call "%~dp0..\pack.bat"
if errorlevel 1 exit /b 1

set WINDRES="%MINGW%\bin\windres.exe"
set CLANG="%MINGW%\bin\clang++.exe"
set CXXFLAGS=-std=c++17 -O2 -fstack-protector-strong -static -municode -mwindows -finput-charset=UTF-8 -fexec-charset=UTF-8 -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNTDDI_VERSION=0x0A000000
set LIBS=-luser32 -lgdi32 -lshell32 -ladvapi32 -lole32 -luuid

%WINDRES% -I "%MINGW%\include" -i uninstall.rc -o uninstall_res.o
if errorlevel 1 exit /b 1
%CLANG% %CXXFLAGS% -DKEYWAVE_UNINSTALLER=1 installer.cpp uninstall_res.o -o uninstall.exe %LIBS%
if errorlevel 1 exit /b 1

%WINDRES% -I "%MINGW%\include" -i setup.rc -o setup_res.o
if errorlevel 1 exit /b 1
%CLANG% %CXXFLAGS% installer.cpp setup_res.o -o "%~dp0..\dist\KeyWaveSetup.exe" %LIBS%
if errorlevel 1 exit /b 1

echo Installer OK: dist\KeyWaveSetup.exe
