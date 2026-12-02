@echo off
setlocal
set MINGW=D:\tools\cangjie\mingw\llvm-mingw-20260602-ucrt-x86_64
set CANGJIE_HOME=D:\tools\cangjie
set PATH=%CANGJIE_HOME%\bin;%CANGJIE_HOME%\tools\bin;%CANGJIE_HOME%\tools\lib;%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative;%MINGW%\bin;%PATH%

cd /d "%~dp0renderer"
"%MINGW%\bin\windres.exe" -i keywave.rc -o keywave_res.o
if errorlevel 1 exit /b 1
"%MINGW%\bin\clang++.exe" -shared -std=c++17 -O2 -fstack-protector-strong -static -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNTDDI_VERSION=0x0A000000 keywave_render.cpp keywave_res.o -o keywave_render.dll -Wl,--out-implib,libkeywave_render.a -luser32 -lgdi32 -lshell32 -ladvapi32 -lshcore -ld3d11 -ldxgi -ld3dcompiler -luuid
if errorlevel 1 exit /b 1

cd /d "%~dp0"
cjpm build
if errorlevel 1 exit /b 1

if exist "target\release\bin" (
    copy /y "renderer\keywave_render.dll" "target\release\bin\" >nul
    copy /y "%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative\libcangjie-runtime.dll" "target\release\bin\" >nul
    copy /y "%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative\libboundscheck.dll" "target\release\bin\" >nul
    echo Build OK: target\release\bin\main.exe
) else (
    echo Build finished, check target directory layout
)
