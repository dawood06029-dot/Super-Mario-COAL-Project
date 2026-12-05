@echo off
rem Build MARIO.COM with NASM (Windows).  Use:  build.bat        or   build.bat debug
cd /d "%~dp0src"
nasm -f bin mario.asm -o ..\MARIO.COM -l mario.lst
if errorlevel 1 goto end
if "%1"=="debug" nasm -f bin -DDEBUG mario.asm -o ..\MARIO_DEBUG.COM
echo built MARIO.COM
:end
