# SUPER MARIO ENGINE — EL2003 COAL Semester Project (BCS Fall 26)

A one-level side-scrolling platform game written entirely in **16-bit x86 real-mode assembly**
(NASM), built as a single-segment `MARIO.COM` and run in **DOSBox 0.74-3**.
All sprites, tiles, screens and the level are original team artwork.

| Item | Value |
|---|---|
| Course | EL2003 Computer Organization and Assembly Language |
| Team | Ahmad Afan Khan (25M-3028); Dawood (25F-3060) |
| Output | `MARIO.COM` (about 20 KB, entry at `100h`) |
| Assembler | NASM 2.x, `cpu 186` (no 386 instructions, only 16-bit registers) |
| Emulator | DOSBox 0.74-3 or later |

## 1. Quick start

```
dosbox -conf dosbox-mario.conf        (or run.bat / run.sh)
```
`dosbox-mario.conf` mounts this folder, starts `MARIO.COM` and uses `cycles=max`.
The game also runs with DOSBox's default settings: speed comes from the timer interrupt, so the
game clock and movement stay correct even when the emulated CPU is slow (tested with
`cycles=3000`).

Build from source (NASM must be installed):

```
build.bat            (Windows)        ./build.sh          (Linux / macOS)
nasm -f bin src/mario.asm -o MARIO.COM    (the same thing by hand)
```

## 2. Controls (Appendix A.3 was not part of our copy of the handout, so this is our mapping)

| Key | Action |
|---|---|
| Left / Right arrow | walk (NumLock arrows work too) |
| Shift (either) | run (higher top speed) |
| Space | jump — hold for a higher jump, tap for a hop. Must be released between jumps |
| P | pause / resume |
| Esc | from the game or pause: back to title; on the title screen: quit to DOS |
| Up / Down, Enter | choose START GAME / EXIT in the menu |
| F1 (title screen) | graphics test screen (colours, rectangles, sprites, mirror, half-transparency, clipping) |

## 3. Game rules implemented (Section 5)

Every rule below is implemented and was exercised in DOSBox (see the report screenshots).

* **Movement:** acceleration / friction / braking, walk 2.5 px per frame, run 3.5 px per frame,
  gravity 0.375 px per frame², jump about 3.8 tiles high with variable height (release Space to
  cut the jump), maximum fall speed 7 px per frame (always less than one tile).
* **Camera:** follows Mario once he passes mid-screen, clamped to 640 px, never scrolls back,
  invisible wall at the left edge, level ends at x = 944.
* **Level:** 60 × 12 tiles. 2 pits (3 and 2 tiles wide), 2 pipes (2 and 3 tiles high), 3 coin
  blocks, 2 mushroom blocks (one early), brick groups (7 bricks), 13 free coins (above pits and on
  top of the brick group), 4 Goombas, 2 Koopas, a four-step staircase, a 7-tile flag pole with base
  block and a castle.
* **Enemies:** Goomba walks and falls off ledges; Koopa turns at edges; both turn at walls and at
  each other. Stomp: Goomba flattens, Koopa becomes a shell; touching a shell kicks it (+400),
  sliding shells remove everything they touch (+500 each). Stomp chain 100 / 200 / 400 / 500 / 800
  / 1000 / 2000 / 4000 / 5000 / 8000, the 11th stomp gives a 1-UP; the chain resets on landing.
* **Blocks:** "?" block gives a coin (+200) or a mushroom (+1000, Small → Super); brick breaks
  only for Super Mario (+50); used blocks turn dark; 100 coins = extra life.
* **Health:** HP 1 (Small) / 2 (Super), two hearts in the HUD; a hit as Super shrinks Mario and
  gives 2 s of blinking invulnerability; a hit as Small, a pit or time-out costs a life.
* **Clock:** 300 units, one per real second derived from the timer tick counter.
* **Win:** flag points by height (5000 / 2000 / 800 / 400 / 100), slide down, walk to the castle,
  time bonus (time × 50) on the LEVEL COMPLETE screen.
* **Screens / states:** Title, Playing, Paused, Dying, Life-lost, Win, Level-complete, Game-over,
  Exit (plus a Test screen). Replay without restarting the program: `ResetLevel` and `NewGame`.

## 4. Design choices (as asked in Section 4 of the handout)

* **Memory:** the `.COM` shrinks its own block to 64 KB (`INT 21h/4Ah`), then allocates a
  64 000-byte frame-buffer segment with `INT 21h/48h` and frees it on exit. All drawing goes to
  this buffer; once per timer tick it is copied to `A000h` with `REP MOVSW` (after waiting for
  vertical retrace). The buffer is cleared with `REP STOSW`.
* **Calling convention:** parameters are pushed on the stack (first parameter first), the callee
  removes them with `RET 2n`; the last parameter is at `[bp+4]`. Every procedure preserves all
  registers it does not use for its result (results come back in `AX`/`AL`).
* **Fixed point:** velocities are 8.8 signed words (high byte = pixels, low byte = fraction).
  Positions are a 16-bit whole-pixel word plus an 8-bit fraction byte (the level is 960 px wide,
  more than one byte can hold); the sum is done with `ADD` on the fraction and `ADC` on the whole
  part.
* **Score:** 32-bit (two words, `ADD`/`ADC`), clamped at 999 999; displayed by repeated division
  by 10 with the digits pushed and popped.
* **Interrupts:** own `INT 09h` (keyboard: held table + fresh-press table, E0 prefix and NumLock
  fake-shift handled) and own `INT 08h` (PIT reprogrammed to 30 Hz, tick counter, chains to the BIOS
  handler at 18.2 Hz so the DOS clock stays right). Exit restores both vectors, the timer rate,
  the speaker and text mode.
* **Level data:** `map_text` in `src/mario.asm` is a readable 60 × 12 character map; `BuildMap`
  converts it to tile codes (position of the character in `tile_chars` = tile code) once at start.
  `map_orig` is never changed; `map_work` is what the game edits; restart is one `REP MOVSW`.
* **Tile codes:** 0 sky, 1 grass ground, 2 dirt, 3 brick, 4 "?" coin, 5 "?" mushroom, 6 used,
  7 stair, 8–11 pipe TL/TR/BL/BR, 12 coin, 13 pole, 14 pole top, 15 pole base, 16 castle wall,
  17 battlement, 18 castle door. Solid / opaque / bitmap are looked up in three tables.
* **Entities:** a table of 10 records × 16 bytes (type, state, x, y, speed, direction, timer,
  fractions, vy, anim, ground flag); mushrooms use the free records.
* **Fonts:** the BIOS 8x8 ROM font found with `INT 10h AX=1130h`.
* **Game states:** a state byte indexes a jump table (`state_table`); each handler runs once per
  timer tick. TITLE →(Enter) PLAYING ↔(P) PAUSED; PLAYING →(death) DYING →(lives left) LIFE LOST
  → PLAYING, or → GAME OVER → TITLE; PLAYING →(flag) WIN → LEVEL COMPLETE → TITLE; Esc → TITLE /
  EXIT.
* **Frame order (Playing):** tick wait → keys → hero → enemies → hero/entity collisions → coins →
  clock → pit/time/flag checks → camera → draw → copy to screen.

## 5. Division of modules

The project is completed by a two-member team. Modules 1–7 are assigned to Ahmad,
Modules 8–14 are assigned to Dawood, and Module 15 is shared by both members.
The shared module is counted as a contribution by each member.

| Member | Registration number | Assigned modules |
|---|---|---|
| Ahmad Afan Khan | 25M-3028 | Modules 1–7 (7 modules) |
| Dawood | 25F-3060 | Modules 8–14 (7 modules) and Module 15 (shared; 8 modules credited including the shared module) |
| Both members | — | Module 15: Win, lose, restart, and exit |

## 6. Bonus features (listed as required by the handout)

* PC-speaker sound effects (jump, coin, stomp, kick, mushroom, bump, break, hurt, death, flag).
* Walking animation for Mario (two run frames), Goomba and Koopa.
* Parallax: clouds scroll at half the camera speed.
* "Hurry" warning: the TIME number blinks red below 100.
* Popping coin effect above "?" blocks; sliding flag cloth.
* Built-in graphics test screen (F1 on the title).

## 7. Repository layout

```
MARIO.COM              release build (tested in DOSBox 0.74-3)
README.md              this file
build.bat / build.sh   build scripts          run.bat / run.sh + dosbox-mario.conf   launch scripts
src/mario.asm          all game code (about 4000 lines, every procedure has a header comment)
src/sprites.inc        palette and bitmaps, GENERATED by tools/gen_art.py
tools/gen_art.py       original ASCII-art sprites/tiles -> sprites.inc (+ preview PNG)
tools/gen_map.py       builds / checks the level rows used in mario.asm (Section 5.15 minimums)
tools/play.py          test driver: runs DOSBox under Xvfb, injects keys, takes screenshots
screenshots/           the screenshots used in the report
```

## 8. Testing and developer build

`build.sh debug` (or `build.bat debug`) also produces `MARIO_DEBUG.COM`, assembled with
`-DDEBUG`. It adds developer teleports that were used to reproduce rules deterministically for the
screenshots (F2 jump forward, F3 Super Mario, F4/F12 flag pole, F5 5 seconds left, F6–F8, F10,
F11 positions below blocks / above enemies). **`MARIO.COM` is built without them** and contains
no cheat keys.

## 9. Notes

* The handout copy we received contained 21 of its 27 pages, so Appendix A (tables A.1–A.5) was
  not available. The key map, tile codes and physics constants above are our own, chosen to
  satisfy Section 5 (jump height, pipe / pit sizes, speeds at 30 frames per second).
* Repository: https://github.com/dawood06029-dot/Super-Mario-COAL-Project
* Suggested commit history: `Module 1: COM skeleton and clean exit`, `Module 2: VGA mode 13h,
  palette, PutPixel, FillRect`, `Module 3: level text map and DrawMap`, … one commit per module.
