#!/bin/sh
# Build MARIO.COM with NASM (Linux / macOS).  Add "debug" for the test build.
cd "$(dirname "$0")/src" || exit 1
nasm -f bin mario.asm -o ../MARIO.COM -l mario.lst || exit 1
[ "$1" = "debug" ] && nasm -f bin -DDEBUG mario.asm -o ../MARIO_DEBUG.COM
echo "built MARIO.COM"
