@echo off
setlocal
set CANGJIE_HOME=D:\tools\cangjie
call "%~dp0build.bat"
if errorlevel 1 exit /b 1

if not exist "%~dp0dist" mkdir "%~dp0dist"
copy /y "%~dp0target\release\bin\main.exe" "%~dp0dist\keywave.exe" >nul
copy /y "%~dp0renderer\keywave_render.dll" "%~dp0dist\keywave_render.dll" >nul
copy /y "%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative\libcangjie-runtime.dll" "%~dp0dist\libcangjie-runtime.dll" >nul
copy /y "%CANGJIE_HOME%\runtime\lib\windows_x86_64_cjnative\libboundscheck.dll" "%~dp0dist\libboundscheck.dll" >nul
if exist "%SystemRoot%\System32\d3dcompiler_47.dll" copy /y "%SystemRoot%\System32\d3dcompiler_47.dll" "%~dp0dist\d3dcompiler_47.dll" >nul
copy /y "%~dp0README.md" "%~dp0dist\README.md" >nul
echo Packed to dist\
