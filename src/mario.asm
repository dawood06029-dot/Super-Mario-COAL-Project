; =============================================================================
;  SUPER MARIO ENGINE  -  EL2003 Computer Organization and Assembly Language
;  Semester Project (Fall 2026)       16-bit x86 real mode, NASM, DOSBox
;
;  Output : MARIO.COM  (single segment .COM program, entry at 100h)
;  Build  : nasm -f bin mario.asm -o MARIO.COM        (see build.bat / build.sh)
;
;  How the program is organised (the same order as the 15 project modules):
;    Phase 1  Module 1  program skeleton, constants, clean exit
;             Module 2  VGA mode 13h, palette, PutPixel / FillRect
;             Module 3  level map (text -> tile codes), DrawTile / DrawMap / GetTile
;    Phase 2  Module 4  sprites (clipping, mirroring, half-transparent)
;             Module 5  off-screen frame buffer, REP STOSW / REP MOVSW
;             Module 6  camera and scrolling
;    Phase 3  Module 7  own keyboard interrupt handler (INT 09h)
;             Module 8  own timer interrupt handler  (INT 08h) + game clock
;    Phase 4  Module 9  player movement and physics (8.8 fixed point)
;             Module 10 collision detection (tiles and rectangles)
;             Module 11 enemies, shells (record table)
;             Module 12 blocks, coins, mushroom
;             Module 13 score (32 bit), health, lives, HUD
;    Phase 5  Module 14 game states, screens and menus
;             Module 15 win / lose / restart / clean exit
;
;  Calling convention used everywhere
;    * parameters are PUSHed on the stack, first parameter first;
;      the callee removes them with  RET 2*n
;    * inside a procedure BP is the frame pointer, the LAST parameter is at
;      [bp+4], the one before it at [bp+6] and so on
;    * a procedure preserves every register it does not use to return a value
;      (results come back in AX / AL)
;    * the direction flag is always clear (CLD done once at start)
; =============================================================================

        cpu     186                     ; 16-bit code only (no 386 instructions)
        bits    16
        org     100h

        jmp     main                    ; .COM entry at 100h: jump over data

; ------------------------------------------------------------------------------
; Small helper macros: save / restore a list of registers in matching order
; ------------------------------------------------------------------------------
%macro PUSHR 1-*
  %rep %0
        push    %1
  %rotate 1
  %endrep
%endmacro
%macro POPR 1-*
  %rep %0
  %rotate -1
        pop     %1
  %endrep
%endmacro

; ==============================================================================
;  CONSTANTS  (Module 1)
; ==============================================================================
SCREEN_W        equ 320                 ; Mode 13h
SCREEN_H        equ 200
TILE            equ 16                  ; tile size in pixels
MAP_W           equ 60                  ; level width in tiles  (960 px)
MAP_H           equ 12                  ; level height in tiles (row 0 = HUD)
LEVEL_PX        equ MAP_W*TILE          ; 960
VIEW_H          equ MAP_H*TILE          ; 192 : map area, below it a black strip
CAM_MAX         equ LEVEL_PX-SCREEN_W   ; 640 : last camera position
HERO_MAXX       equ LEVEL_PX-TILE       ; 944 : right end of the level for Mario
HERO_START_X    equ 32
GROUND_Y        equ 10*TILE             ; y of the ground surface (row 10)

; --- palette indices (our own palette, see sprites.inc) ----------------------
C_BLACK         equ 0
C_SKY           equ 1
C_WHITE         equ 2
C_LGRAY         equ 3
C_RED           equ 4
C_BRICK         equ 8
C_GREEN         equ 11
C_GOLD          equ 15
C_DARK          equ 16                  ; opaque near-black
C_YELLOW        equ 28                  ; HUD / menu yellow
C_GRAY          equ 30
C_ORANGE        equ 31

; --- keyboard scan codes (set 1) ---------------------------------------------
SC_ESC          equ 01h
SC_ENTER        equ 1Ch
SC_P            equ 19h
SC_LSHIFT       equ 2Ah
SC_RSHIFT       equ 36h
SC_SPACE        equ 39h
SC_UP           equ 48h
SC_LEFT         equ 4Bh
SC_RIGHT        equ 4Dh
SC_DOWN         equ 50h
SC_F1           equ 3Bh

; --- game states (index into state_table) -------------------------------------
ST_TITLE        equ 0
ST_PLAYING      equ 1
ST_PAUSED       equ 2
ST_DYING        equ 3
ST_LIFELOST     equ 4
ST_WIN          equ 5
ST_COMPLETE     equ 6
ST_GAMEOVER     equ 7
ST_EXIT         equ 8
ST_TEST         equ 9

; --- tile codes (Appendix A.2 style table) ------------------------------------
T_SKY           equ 0
T_GROUND        equ 1                   ; grass on top
T_DIRT          equ 2
T_BRICK         equ 3
T_QCOIN         equ 4                   ; "?" block that holds a coin
T_QMUSH         equ 5                   ; "?" block that holds a mushroom
T_EMPTY         equ 6                   ; used block
T_STAIR         equ 7
T_PIPETL        equ 8
T_PIPETR        equ 9
T_PIPEBL        equ 10
T_PIPEBR        equ 11
T_COIN          equ 12                  ; not solid
T_POLE          equ 13                  ; not solid
T_POLETOP       equ 14                  ; not solid
T_BASE          equ 15                  ; flag pole base block (solid)
T_CWALL         equ 16                  ; castle (decoration)
T_CBAT          equ 17
T_CDOOR         equ 18
T_COUNT         equ 19

; --- flag pole ---------------------------------------------------------------
POLE_COL        equ 57
POLE_X          equ POLE_COL*TILE       ; 912
POLE_HIT_X      equ POLE_X+6            ; thin hit box in the middle of the tile
POLE_HIT_W      equ 4
POLE_TOP_Y      equ 2*TILE              ; pole occupies rows 2..8
POLE_HIT_H      equ 7*TILE
POLE_BASE_Y     equ 9*TILE              ; top of the base block

; --- physics, 8.8 fixed point, tuned for 30 frames per second ----------------
ACCEL           equ 0030h               ; 0.1875 px/frame^2
FRICTION        equ 0020h
BRAKE           equ 0060h
WALK_MAX        equ 0280h               ; 2.5 px/frame
RUN_MAX         equ 0380h               ; 3.5 px/frame
GRAVITY         equ 0060h               ; 0.375 px/frame^2
FALL_MAX        equ 0700h               ; 7 px/frame  (< one tile)
JUMP_V          equ 0700h               ; initial jump speed  (about 3.8 tiles)
JUMP_CUT        equ 0300h               ; upward speed cut-off when Space released
BOUNCE_LO       equ 0300h               ; stomp bounce
BOUNCE_HI       equ 0500h               ; stomp bounce with Space held
ENT_GRAVITY     equ 0040h
INVULN_FRAMES   equ 60                  ; 2 seconds
TICKS_PER_SEC   equ 30
START_TIME      equ 300
START_LIVES     equ 3
MAX_LIVES       equ 99
KICK_GRACE      equ 8                   ; shell ignores Mario for 8 frames
FLAT_FRAMES     equ 30                  ; flat Goomba stays for 1 second

; --- enemy record (16 bytes)  Module 11 --------------------------------------
E_TYPE          equ 0                   ; 0 none, 1 goomba, 2 koopa, 3 mushroom
E_STATE         equ 1
E_X             equ 2                   ; word, world x (pixels)
E_Y             equ 4                   ; word, top y
E_SPEED         equ 6                   ; word, 8.8 magnitude
E_DIR           equ 8                   ; signed byte: +1 right, -1 left
E_TIMER         equ 9
E_XF            equ 10                  ; fraction bytes
E_YF            equ 11
E_VY            equ 12                  ; word, 8.8 signed
E_ANIM          equ 14
E_GROUND        equ 15                  ; 1 when standing on something
E_SIZE          equ 16
E_COUNT         equ 10

ET_NONE         equ 0
ET_GOOMBA       equ 1
ET_KOOPA        equ 2
ET_MUSH         equ 3

ES_IDLE         equ 0                   ; waiting until it comes near the screen
ES_WALK         equ 1
ES_FLAT         equ 2                   ; flattened Goomba
ES_SHELL        equ 3                   ; stationary shell
ES_SLIDE        equ 4                   ; sliding shell

SPEED_GOOMBA    equ 0080h               ; 0.5 px/frame
SPEED_KOOPA     equ 00C0h               ; 0.75
SPEED_SHELL     equ 0300h               ; 3.0
SPEED_MUSH      equ 0100h               ; 1.0

PIT_DIV         equ 39773               ; 1193182 / 39773 = 30.0 Hz timer rate
CHAIN_STEP      equ 6069                ; 18.2065/30.0004 * 10000 : chain to BIOS at 18.2 Hz

; ==============================================================================
;  PROGRAM START  (Module 1: .COM skeleton, memory set-up, clean exit)
; ==============================================================================

; -----------------------------------------------------------------------------
; main
;   Purpose : Program entry point: set up memory, hooks, video, run the game loop, then shut down
;   Inputs  : none (.COM start: CS=DS=ES=SS)
;   Outputs : never returns; ends with DOS function 4Ch
;   Changes : everything (it is the main program)
; -----------------------------------------------------------------------------
main:
        cld
        ; ---- give back the memory behind our 64 KB segment (ES = PSP = CS) ---
        mov     bx, 1000h               ; keep 4096 paragraphs = 64 KB
        mov     ah, 4Ah
        int     21h
        ; ---- allocate a 64000 byte frame buffer segment ----------------------
        mov     bx, 4000                ; 4000 paragraphs = 64000 bytes
        mov     ah, 48h
        int     21h
        jc      .nomem
        mov     [fb_seg], ax
        mov     [draw_seg], ax

        call    InitFont                ; remember where the BIOS 8x8 font is
        call    BuildMap                ; level text -> tile codes (original map)
        call    InstallKeyboard         ; Module 7
        call    InstallTimer            ; Module 8
        call    InitVideo               ; Module 2
        mov     byte [state], ST_TITLE
        mov     byte [state_first], 1

.loop:
        call    WaitTick                ; speed comes from the timer interrupt
        xor     bh, bh
        mov     bl, [state]
        shl     bx, 1
        call    word [state_table+bx]   ; run one frame of the current state
        cmp     byte [state], ST_EXIT
        jne     .loop

        call    ShutDown                ; restore vectors, timer, text mode
        mov     ax, 4C00h               ; DOS: terminate, return code 0
        int     21h

.nomem:
        mov     dx, msg_nomem
        mov     ah, 09h
        int     21h
        mov     ax, 4C01h
        int     21h


; -----------------------------------------------------------------------------
; ShutDown
;   Purpose : The single exit path: restore timer rate, both vectors, speaker, text mode, free memory
;   Inputs  : none
;   Outputs : none
;   Changes : none (all registers preserved)
; -----------------------------------------------------------------------------
ShutDown:
        pusha
        push    ds
        cli
        ; timer: back to 18.2 Hz and original vector
        mov     al, 36h
        out     43h, al
        xor     al, al
        out     40h, al
        out     40h, al
        mov     dx, [old08]
        mov     ax, [old08+2]
        mov     ds, ax
        mov     ax, 2508h
        int     21h
        pop     ds
        push    ds
        ; keyboard: original vector
        mov     dx, [old09]
        mov     ax, [old09+2]
        mov     ds, ax
        mov     ax, 2509h
        int     21h
        pop     ds
        ; PC speaker off
        in      al, 61h
        and     al, 0FCh
        out     61h, al
        sti
        ; back to text mode
        mov     ax, 0003h
        int     10h
        ; free the frame buffer
        push    es
        mov     ax, [fb_seg]
        mov     es, ax
        mov     ah, 49h
        int     21h
        pop     es
        popa
        ret

; ==============================================================================
;  Module 7 : KEYBOARD INTERRUPT HANDLER (INT 09h)
;  keytab[sc]  = 1 while the key is held       (128 byte key-state table)
;  keyedge[sc] = 1 once for every fresh press   (consumed by KeyEdge)
; ==============================================================================

; -----------------------------------------------------------------------------
; InstallKeyboard
;   Purpose : Save the old INT 09h vector and install Int09Handler
;   Inputs  : none
;   Outputs : [old09]
;   Changes : none
; -----------------------------------------------------------------------------
InstallKeyboard:
        pusha
        push    es
        mov     ax, 3509h               ; get old vector -> ES:BX
        int     21h
        mov     [old09], bx
        mov     [old09+2], es
        pop     es
        mov     dx, Int09Handler
        mov     ax, 2509h               ; set new vector (DS:DX)
        int     21h
        popa
        ret

; -----------------------------------------------------------------------------
; Int09Handler
;   Purpose : Keyboard interrupt: read port 60h, maintain keytab[] (held) and keyedge[] (fresh press)
;   Inputs  : hardware scan code
;   Outputs : keytab, keyedge, kb_e0
;   Changes : none (AX,BX,DS saved; EOI sent)
; -----------------------------------------------------------------------------
Int09Handler:
        push    ax
        push    bx
        push    ds
        mov     ax, cs
        mov     ds, ax
        in      al, 60h                 ; scan code from the keyboard controller
        cmp     al, 0E0h                ; extended prefix (arrow keys etc.)
        je      .prefix
        cmp     al, 0E1h                ; pause-key prefix
        je      .prefix
        mov     ah, al                  ; AH = raw code, AL = code without bit 7
        and     al, 7Fh
        cmp     byte [kb_e0], 0
        je      .real
        mov     byte [kb_e0], 0         ; code that follows an E0 byte
        cmp     al, 2Ah                 ; "fake shift" sent with NumLock arrows
        je      .done
        cmp     al, 36h
        je      .done
.real:
        xor     bh, bh
        mov     bl, al
        test    ah, 80h                 ; bit 7 set = key release
        jnz     .release
        cmp     byte [keytab+bx], 0     ; fresh press (not typematic repeat)?
        jne     .held
        mov     byte [keyedge+bx], 1
.held:
        mov     byte [keytab+bx], 1
        jmp     short .done
.release:
        mov     byte [keytab+bx], 0
        jmp     short .done
.prefix:
        mov     byte [kb_e0], 1
.done:
        mov     al, 20h                 ; end of interrupt
        out     20h, al
        pop     ds
        pop     bx
        pop     ax
        iret

; -----------------------------------------------------------------------------
; KeyEdge
;   Purpose : Test and clear the 'freshly pressed' flag of one key
;   Inputs  : [stack] scancode
;   Outputs : AL = 1 if the key was pressed since last asked
;   Changes : AX
; -----------------------------------------------------------------------------
KeyEdge:
        push    bp
        mov     bp, sp
        push    bx
        mov     bx, [bp+4]
        xor     ax, ax
        xchg    [keyedge+bx], al
        pop     bx
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; ClearKeys
;   Purpose : Forget all pending fresh key presses
;   Inputs  : none
;   Outputs : keyedge[] = 0
;   Changes : none
; -----------------------------------------------------------------------------
ClearKeys:
        pusha
        push    es
        push    cs
        pop     es
        mov     di, keyedge
        mov     cx, 64
        xor     ax, ax
        rep     stosw
        pop     es
        popa
        ret

; -----------------------------------------------------------------------------
; AnyKeyEdge
;   Purpose : Was any key freshly pressed?
;   Inputs  : none
;   Outputs : AL = 1 if yes, else 0
;   Changes : AX
; -----------------------------------------------------------------------------
AnyKeyEdge:
        push    cx
        push    si
        mov     si, keyedge
        mov     cx, 128
        xor     ax, ax
.l:     or      al, [si]
        inc     si
        loop    .l
        and     ax, 1
        pop     si
        pop     cx
        ret

; ==============================================================================
;  Module 8 : TIMER INTERRUPT HANDLER (INT 08h) AND GAME CLOCK
;  The PIT is programmed to 30 Hz.  The handler counts ticks and chains to the
;  BIOS handler about 18.2 times per second so the DOS clock stays correct.
; ==============================================================================

; -----------------------------------------------------------------------------
; InstallTimer
;   Purpose : Save INT 08h, install Int08Handler and set the PIT to 30 Hz
;   Inputs  : none
;   Outputs : [old08]
;   Changes : none
; -----------------------------------------------------------------------------
InstallTimer:
        pusha
        push    es
        mov     ax, 3508h
        int     21h
        mov     [old08], bx
        mov     [old08+2], es
        pop     es
        cli
        mov     dx, Int08Handler
        mov     ax, 2508h
        int     21h
        mov     al, 36h                 ; channel 0, mode 3, 16-bit divisor
        out     43h, al
        mov     ax, PIT_DIV
        out     40h, al
        mov     al, ah
        out     40h, al
        sti
        popa
        ret

; -----------------------------------------------------------------------------
; Int08Handler
;   Purpose : Timer interrupt: count a tick, chain to the BIOS handler about 18.2 times per second
;   Inputs  : hardware
;   Outputs : [ticks], [chain_acc]
;   Changes : none (AX, DS saved)
; -----------------------------------------------------------------------------
Int08Handler:
        push    ax
        push    ds
        mov     ax, cs
        mov     ds, ax
        inc     word [ticks]            ; one more frame time has passed
        mov     ax, [chain_acc]
        add     ax, CHAIN_STEP
        cmp     ax, 10000
        jb      .nochain
        sub     ax, 10000
        mov     [chain_acc], ax
        pop     ds
        pop     ax
        jmp     far [cs:old08]          ; chain: BIOS handler sends EOI and IRETs
.nochain:
        mov     [chain_acc], ax
        mov     al, 20h                 ; end of interrupt
        out     20h, al
        pop     ds
        pop     ax
        iret

; -----------------------------------------------------------------------------
; WaitTick
;   Purpose : Sleep (HLT) until the tick counter changes; compute ticks elapsed (1-4)
;   Inputs  : [ticks]
;   Outputs : [elapsed], [last_tick]
;   Changes : none
; -----------------------------------------------------------------------------
WaitTick:
        push    ax
.wait:  mov     ax, [ticks]
        cmp     ax, [last_tick]
        jne     .got
        hlt                             ; sleep until the next interrupt
        jmp     .wait
.got:   mov     ax, [ticks]
        sub     ax, [last_tick]
        cmp     ax, 4                   ; never let one slow frame jump the clock
        jbe     .ok
        mov     ax, 4
.ok:    mov     [elapsed], ax
        mov     ax, [ticks]
        mov     [last_tick], ax
        pop     ax
        ret

; ==============================================================================
;  Module 2 : VIDEO MODE, PALETTE, PutPixel, FillRect
; ==============================================================================

; -----------------------------------------------------------------------------
; InitVideo
;   Purpose : Enter VGA mode 13h and load our 32-colour palette through the DAC ports
;   Inputs  : none
;   Outputs : video mode 13h, palette loaded
;   Changes : none
; -----------------------------------------------------------------------------
InitVideo:
        pusha
        mov     ax, 0013h               ; VGA 320x200, 256 colours
        int     10h
        mov     dx, 3C8h                ; DAC write index
        xor     al, al
        out     dx, al
        inc     dx                      ; 3C9h DAC data
        mov     si, palette
        mov     cx, PAL_COUNT*3
        rep     outsb
        popa
        ret

; -----------------------------------------------------------------------------
; InitFont
;   Purpose : Ask the BIOS (INT 10h AX=1130h) where the 8x8 font bitmaps are
;   Inputs  : none
;   Outputs : [font_seg]:[font_off]
;   Changes : none
; -----------------------------------------------------------------------------
InitFont:
        pusha
        push    es
        push    bp
        mov     ax, 1130h
        mov     bh, 3                   ; 8x8 font, characters 0-127
        int     10h                     ; ES:BP -> font table
        mov     [font_off], bp
        mov     [font_seg], es
        pop     bp
        pop     es
        popa
        ret

; -----------------------------------------------------------------------------
; PutPixel
;   Purpose : Draw one pixel (clipped) into the current draw segment
;   Inputs  : [stack] x, y, colour
;   Outputs : pixel written
;   Changes : none
; -----------------------------------------------------------------------------
PutPixel:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, di, es
        mov     bx, [bp+8]              ; x
        mov     ax, [bp+6]              ; y
        cmp     bx, SCREEN_W            ; unsigned compare also rejects negatives
        jae     .out
        cmp     ax, SCREEN_H
        jae     .out
        mov     es, [draw_seg]
        mov     di, ax
        shl     di, 8                   ; y*256
        shl     ax, 6                   ; y*64
        add     di, ax                  ; y*320
        add     di, bx
        mov     al, [bp+4]
        mov     [es:di], al
.out:   POPR    ax, bx, di, es
        pop     bp
        ret     6

; -----------------------------------------------------------------------------
; FillRect
;   Purpose : Fill a rectangle (clipped on all four sides) with one colour
;   Inputs  : [stack] x, y, width, height, colour
;   Outputs : rectangle drawn
;   Changes : none
; -----------------------------------------------------------------------------
FillRect:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, cx, dx, di, es
        mov     ax, [bp+12]             ; x0
        mov     bx, [bp+10]             ; y0
        mov     cx, ax
        add     cx, [bp+8]              ; x1 = x + w
        mov     dx, bx
        add     dx, [bp+6]              ; y1 = y + h
        test    ax, ax                  ; clip left
        jns     .l1
        xor     ax, ax
.l1:    test    bx, bx                  ; clip top
        jns     .l2
        xor     bx, bx
.l2:    cmp     cx, SCREEN_W            ; clip right
        jle     .l3
        mov     cx, SCREEN_W
.l3:    cmp     dx, SCREEN_H            ; clip bottom
        jle     .l4
        mov     dx, SCREEN_H
.l4:    sub     cx, ax                  ; width
        jle     .out
        sub     dx, bx                  ; height
        jle     .out
        mov     es, [draw_seg]
        mov     di, bx                  ; di = y*320 + x
        shl     di, 8
        shl     bx, 6
        add     di, bx
        add     di, ax
        mov     al, [bp+4]
        mov     ah, al
        mov     bx, cx                  ; remember the width
.row:   mov     cx, bx
        shr     cx, 1                   ; words
        rep     stosw
        test    bx, 1
        jz      .even
        stosb
.even:  add     di, SCREEN_W
        sub     di, bx
        dec     dx
        jnz     .row
.out:   POPR    ax, bx, cx, dx, di, es
        pop     bp
        ret     10

; ==============================================================================
;  Module 5 : FRAME BUFFER  (REP STOSW to clear, REP MOVSW to show)
; ==============================================================================

; -----------------------------------------------------------------------------
; ClearFB
;   Purpose : Clear the off-screen buffer: sky colour in the map area, black strip below (REP STOSW)
;   Inputs  : none
;   Outputs : frame buffer cleared
;   Changes : none
; -----------------------------------------------------------------------------
ClearFB:
        pusha
        push    es
        mov     es, [fb_seg]
        xor     di, di
        mov     ax, (C_SKY<<8)|C_SKY
        mov     cx, VIEW_H*SCREEN_W/2
        rep     stosw
        xor     ax, ax
        mov     cx, (SCREEN_H-VIEW_H)*SCREEN_W/2
        rep     stosw
        pop     es
        popa
        ret

; -----------------------------------------------------------------------------
; FlipBuffer
;   Purpose : Wait for vertical retrace and copy the frame buffer to video memory (REP MOVSW)
;   Inputs  : none
;   Outputs : screen updated
;   Changes : none
; -----------------------------------------------------------------------------
FlipBuffer:
        pusha
        push    ds
        push    es
        mov     dx, 3DAh                ; wait for vertical retrace (bounded)
        mov     cx, 0FFFFh
.w1:    in      al, dx
        test    al, 8
        loopnz  .w1
        mov     cx, 0FFFFh
.w2:    in      al, dx
        test    al, 8
        loopz   .w2
        mov     ax, [fb_seg]
        mov     ds, ax
        xor     si, si
        mov     ax, 0A000h
        mov     es, ax
        xor     di, di
        mov     cx, SCREEN_W*SCREEN_H/2
        rep     movsw
        pop     es
        pop     ds
        popa
        ret

; ==============================================================================
;  Module 14 : STATE MACHINE HELPERS
; ==============================================================================

; -----------------------------------------------------------------------------
; ChangeState
;   Purpose : Switch the state machine to a new state and discard stale key presses
;   Inputs  : [stack] new state number
;   Outputs : [state], [state_first]=1
;   Changes : none
; -----------------------------------------------------------------------------
ChangeState:
        push    bp
        mov     bp, sp
        push    ax
        mov     ax, [bp+4]
        mov     [state], al
        mov     byte [state_first], 1
        call    ClearKeys               ; no stale key presses in the new state
        pop     ax
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; St_Exit
;   Purpose : State handler for EXIT; never called because the main loop ends first
;   Inputs  : none
;   Outputs : none
;   Changes : none
; -----------------------------------------------------------------------------
St_Exit:                                ; never reached: loop ends first
        ret


; ==============================================================================
;  Module 3 : LEVEL MAP  (text -> tile codes), GetTile, ResetMap, DrawMap
; ==============================================================================

; -----------------------------------------------------------------------------
; BuildMap
;   Purpose : Translate the readable text map into tile codes (REPNE SCASB) and copy to the working map
;   Inputs  : none
;   Outputs : map_orig, map_work filled
;   Changes : none
; -----------------------------------------------------------------------------
BuildMap:
        pusha
        push    es
        push    ds
        pop     es                      ; ES = DS for SCASB
        mov     si, map_text
        mov     bx, map_orig
        mov     dx, MAP_W*MAP_H
.next:  lodsb
        mov     di, tile_chars
        mov     cx, TC_LEN
        repne   scasb
        jne     .nf
        mov     ax, di
        sub     ax, tile_chars+1        ; index of the match = tile code
        jmp     short .st
.nf:    xor     ax, ax
.st:    mov     [bx], al
        inc     bx
        dec     dx
        jnz     .next
        call    ResetMap                ; working copy = original
        pop     es
        popa
        ret

; -----------------------------------------------------------------------------
; ResetMap
;   Purpose : Restore the working map from the untouched original with one REP MOVSW
;   Inputs  : none
;   Outputs : map_work = map_orig
;   Changes : none
; -----------------------------------------------------------------------------
ResetMap:
        pusha
        push    es
        push    ds
        pop     es
        mov     si, map_orig
        mov     di, map_work
        mov     cx, MAP_W*MAP_H/2
        rep     movsw
        pop     es
        popa
        ret

; -----------------------------------------------------------------------------
; GetTile
;   Purpose : Read the tile code at a pixel position; outside left/right = solid wall, above/below = sky
;   Inputs  : [stack] px, py
;   Outputs : AL = tile code (AH = 0)
;   Changes : AX
; -----------------------------------------------------------------------------
GetTile:
        push    bp
        mov     bp, sp
        PUSHR   bx, cx
        mov     bx, [bp+6]              ; px
        mov     ax, [bp+4]              ; py
        cmp     bx, LEVEL_PX            ; unsigned: negative px is also "outside"
        jae     .wall
        cmp     ax, VIEW_H
        jae     .sky
        shr     bx, 4                   ; column = px / 16
        shr     ax, 4                   ; row    = py / 16
        mov     cx, ax
        shl     ax, 6                   ; row*64
        shl     cx, 2                   ; row*4
        sub     ax, cx                  ; row*60
        add     ax, bx
        mov     bx, ax
        mov     al, [map_work+bx]
        jmp     short .out
.sky:   xor     al, al
        jmp     short .out
.wall:  mov     al, T_STAIR
.out:   xor     ah, ah
        POPR    bx, cx
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; SolidAt
;   Purpose : Is the tile at this pixel solid? (uses the tile_solid table)
;   Inputs  : [stack] px, py
;   Outputs : AL = 1 solid / 0 not solid
;   Changes : AX
; -----------------------------------------------------------------------------
SolidAt:
        push    bp
        mov     bp, sp
        push    bx
        push    word [bp+6]
        push    word [bp+4]
        call    GetTile
        mov     bl, al
        xor     bh, bh
        mov     al, [tile_solid+bx]
        xor     ah, ah
        pop     bx
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; SetTile
;   Purpose : Change one tile of the WORKING map
;   Inputs  : [stack] column, row, tile code
;   Outputs : map_work changed
;   Changes : none
; -----------------------------------------------------------------------------
SetTile:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, cx
        mov     ax, [bp+6]              ; row
        mov     cx, ax
        shl     ax, 6
        shl     cx, 2
        sub     ax, cx                  ; row*60
        add     ax, [bp+8]              ; + col
        mov     bx, ax
        mov     al, [bp+4]
        mov     [map_work+bx], al
        POPR    ax, bx, cx
        pop     bp
        ret     6

; -----------------------------------------------------------------------------
; DrawTile
;   Purpose : Draw one 16x16 tile; fast REP MOVSW path for opaque tiles that are fully on screen
;   Inputs  : [stack] x, y, tile code
;   Outputs : tile drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawTile:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, cx, si, di, es
        mov     bx, [bp+4]              ; tile code
        and     bx, 00FFh
        mov     al, [tile_opaque+bx]
        shl     bx, 1
        mov     si, [tile_gfx+bx]
        test    si, si
        jz      .out
        test    al, al
        jz      .slow
        mov     ax, [bp+8]              ; x
        test    ax, ax
        js      .slow
        cmp     ax, SCREEN_W-TILE
        jg      .slow
        mov     es, [draw_seg]          ; --- fast path: 16 rows x 8 words ---
        mov     di, [bp+6]              ; y
        mov     bx, di
        shl     di, 8
        shl     bx, 6
        add     di, bx
        add     di, ax
        add     si, 2                   ; skip the width/height header
        mov     bx, TILE
.row:   mov     cx, TILE/2
        rep     movsw
        add     di, SCREEN_W-TILE
        dec     bx
        jnz     .row
        jmp     short .out
.slow:  push    word [bp+8]             ; clipped, transparent path
        push    word [bp+6]
        push    si
        push    0
        call    DrawSprite
.out:   POPR    ax, bx, cx, si, di, es
        pop     bp
        ret     6

; -----------------------------------------------------------------------------
; DrawMap
;   Purpose : Draw the visible part of the working map (first column = camera/16, offset -(camera mod 16))
;   Inputs  : none (uses camera_x)
;   Outputs : map drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawMap:
        pusha
        mov     ax, [camera_x]
        mov     bx, ax
        shr     bx, 4                   ; BX = first map column
        and     ax, 15
        neg     ax                      ; AX = screen x of that column
        mov     cx, 21                  ; 20 visible columns + 1 partial
.col:   cmp     bx, MAP_W
        jae     .done
        push    ax
        push    bx
        push    cx
        ; walk down the column: SI -> map_work[col], step 60 bytes per row
        mov     si, bx
        add     si, map_work
        xor     di, di                  ; di = y
        mov     cx, MAP_H
.row:   mov     dl, [si]
        test    dl, dl
        jz      .skip
        push    ax                      ; x
        push    di                      ; y
        xor     dh, dh
        push    dx                      ; code
        call    DrawTile
.skip:  add     si, MAP_W
        add     di, TILE
        loop    .row
        pop     cx
        pop     bx
        pop     ax
        add     ax, TILE
        inc     bx
        loop    .col
.done:  popa
        ret

; ==============================================================================
;  Module 4 : SPRITES
;  DrawSprite(x, y, address, flags)
;     bitmap = db width, height, then width*height colour bytes (0 = transparent)
;     flags bit0 = mirror horizontally, bit1 = half transparent (checkerboard)
;     clips against all four screen edges, never writes outside the buffer
; ==============================================================================

; -----------------------------------------------------------------------------
; DrawSprite
;   Purpose : Draw a bitmap with clipping on all edges; optional mirror and half-transparent mode
;   Inputs  : [stack] x, y, bitmap address, flags (bit0 mirror, bit1 dither)
;   Outputs : sprite drawn (colour 0 = transparent)
;   Changes : none
; -----------------------------------------------------------------------------
DrawSprite:
        push    bp
        mov     bp, sp
        sub     sp, 16                  ; local variables
        PUSHR   ax, bx, cx, dx, si, di, es
%define S_X     word [bp+10]
%define S_Y     word [bp+8]
%define S_ADR   word [bp+6]
%define S_FLG   word [bp+4]
%define L_W     word [bp-2]
%define L_H     word [bp-4]
%define L_R0    word [bp-6]             ; first visible row
%define L_R1    word [bp-8]             ; one past the last visible row
%define L_C0    word [bp-10]            ; first visible column
%define L_C1    word [bp-12]            ; one past the last visible column
%define L_RP    word [bp-14]            ; pointer to the current source row
%define L_DM    word [bp-16]            ; dither mask (0 or 1)
        mov     si, S_ADR
        xor     ah, ah
        mov     al, [si]
        mov     L_W, ax
        mov     al, [si+1]
        mov     L_H, ax
        ; ---- vertical clipping ----
        xor     ax, ax                  ; r0 = max(0, -y)
        mov     bx, S_Y
        test    bx, bx
        jns     .r0
        mov     ax, bx
        neg     ax
.r0:    mov     L_R0, ax
        mov     ax, SCREEN_H            ; r1 = min(h, 200 - y)
        sub     ax, S_Y
        cmp     ax, L_H
        jle     .r1
        mov     ax, L_H
.r1:    mov     L_R1, ax
        ; ---- horizontal clipping ----
        xor     ax, ax                  ; c0 = max(0, -x)
        mov     bx, S_X
        test    bx, bx
        jns     .c0
        mov     ax, bx
        neg     ax
.c0:    mov     L_C0, ax
        mov     ax, SCREEN_W            ; c1 = min(w, 320 - x)
        sub     ax, S_X
        cmp     ax, L_W
        jle     .c1
        mov     ax, L_W
.c1:    mov     L_C1, ax
        mov     ax, L_R0                ; nothing visible?
        cmp     ax, L_R1
        jge     .out
        mov     ax, L_C0
        cmp     ax, L_C1
        jge     .out
        mov     ax, S_FLG               ; dither mask
        shr     ax, 1
        and     ax, 1
        mov     L_DM, ax
        ; source row pointer = address + 2 + r0*w
        mov     ax, L_R0
        mul     word L_W
        add     ax, S_ADR
        add     ax, 2
        mov     L_RP, ax
        mov     es, [draw_seg]
        mov     bx, L_R0                ; BX = current row
.row:   ; destination offset = (y+row)*320 + x + c0
        mov     ax, S_Y
        add     ax, bx
        mov     di, ax
        shl     di, 8
        shl     ax, 6
        add     di, ax
        add     di, S_X
        add     di, L_C0
        mov     dx, bx                  ; DL bit0 = row parity (for dither)
        mov     cx, L_C1
        sub     cx, L_C0                ; pixels in this row
        test    S_FLG, 1
        jnz     .mirror
        ; ---- normal: left to right ----
        mov     si, L_RP
        add     si, L_C0
.n:     mov     al, [si]
        inc     si
        test    al, al
        jz      .nskip
        mov     ah, cl                  ; dither: skip when (col+row) is odd
        xor     ah, dl
        test    L_DM, 1
        jz      .nput
        test    ah, 1
        jnz     .nskip
.nput:  mov     [es:di], al
.nskip: inc     di
        loop    .n
        jmp     short .next
.mirror:                                ; ---- mirrored: read right to left ----
        mov     si, L_RP
        add     si, L_W
        dec     si
        sub     si, L_C0
.m:     mov     al, [si]
        dec     si
        test    al, al
        jz      .mskip
        mov     ah, cl
        xor     ah, dl
        test    L_DM, 1
        jz      .mput
        test    ah, 1
        jnz     .mskip
.mput:  mov     [es:di], al
.mskip: inc     di
        loop    .m
.next:  mov     ax, L_RP
        add     ax, L_W
        mov     L_RP, ax
        inc     bx
        cmp     bx, L_R1
        jl      .row
.out:   POPR    ax, bx, cx, dx, si, di, es
        mov     sp, bp
        pop     bp
        ret     8
%undef S_X
%undef S_Y
%undef S_ADR
%undef S_FLG
%undef L_W
%undef L_H
%undef L_R0
%undef L_R1
%undef L_C0
%undef L_C1
%undef L_RP
%undef L_DM

; ==============================================================================
;  TEXT  (8x8 BIOS font, scaled with FillRect when scale > 1)
; ==============================================================================

; -----------------------------------------------------------------------------
; DrawChar
;   Purpose : Draw one 8x8 BIOS-font character, scale 1 directly or scaled with FillRect
;   Inputs  : [stack] x, y, character, colour, scale
;   Outputs : character drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawChar:
        push    bp
        mov     bp, sp
        sub     sp, 4
        pusha
        push    ds
        push    es
        mov     ax, [bp+8]              ; character code
        and     ax, 7Fh
        shl     ax, 3                   ; * 8 bytes per glyph
        add     ax, [font_off]
        mov     si, ax
        cmp     word [bp+4], 1
        jne     .scaled
        ; ---- scale 1: write bits straight into the buffer ----
        mov     ax, [bp+12]             ; x
        cmp     ax, SCREEN_W-8
        ja      .out
        mov     bx, [bp+10]             ; y
        cmp     bx, SCREEN_H-8
        ja      .out
        mov     di, bx
        shl     di, 8
        shl     bx, 6
        add     di, bx
        add     di, ax
        mov     dl, [bp+6]              ; colour
        mov     es, [draw_seg]
        mov     ds, [font_seg]          ; DS no longer addresses our variables
        mov     ch, 8
.r1:    lodsb                           ; one font row, bit 7 = leftmost pixel
        mov     ah, al
        mov     bx, di
        mov     cl, 8
.b1:    shl     ah, 1
        jnc     .s1
        mov     [es:bx], dl
.s1:    inc     bx
        dec     cl
        jnz     .b1
        add     di, SCREEN_W
        dec     ch
        jnz     .r1
        jmp     short .out
        ; ---- scale > 1: one FillRect per set bit ----
.scaled:
        mov     ax, [bp+10]
        mov     [bp-4], ax              ; current pixel y
        mov     es, [font_seg]
        xor     bx, bx                  ; row counter
.sr:    mov     ax, [bp+12]
        mov     [bp-2], ax              ; current pixel x
        mov     dl, [es:si]
        inc     si
        mov     cx, 8
.sb:    test    dl, 80h
        jz      .ss
        push    word [bp-2]
        push    word [bp-4]
        push    word [bp+4]
        push    word [bp+4]
        push    word [bp+6]
        call    FillRect
.ss:    shl     dl, 1
        mov     ax, [bp+4]
        add     [bp-2], ax
        loop    .sb
        mov     ax, [bp+4]
        add     [bp-4], ax
        inc     bx
        cmp     bx, 8
        jb      .sr
.out:   pop     es
        pop     ds
        popa
        mov     sp, bp
        pop     bp
        ret     10

; -----------------------------------------------------------------------------
; DrawString
;   Purpose : Draw a zero-terminated string
;   Inputs  : [stack] x, y, string address, colour, scale
;   Outputs : string drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawString:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, si
        mov     si, [bp+8]
        mov     bx, [bp+12]             ; running x
.next:  mov     al, [si]
        inc     si
        test    al, al
        jz      .out
        xor     ah, ah
        push    bx
        push    word [bp+10]
        push    ax
        push    word [bp+6]
        push    word [bp+4]
        call    DrawChar
        mov     ax, [bp+4]
        shl     ax, 3
        add     bx, ax                  ; advance 8*scale pixels
        jmp     short .next
.out:   POPR    ax, bx, si
        pop     bp
        ret     10

; -----------------------------------------------------------------------------
; StringWidth
;   Purpose : Pixel width of a zero-terminated string
;   Inputs  : [stack] string address, scale
;   Outputs : AX = width in pixels
;   Changes : AX
; -----------------------------------------------------------------------------
StringWidth:
        push    bp
        mov     bp, sp
        push    si
        mov     si, [bp+6]
        xor     ax, ax
.l:     cmp     byte [si], 0
        je      .d
        inc     si
        inc     ax
        jmp     short .l
.d:     shl     ax, 3
        cmp     word [bp+4], 1
        je      .x
        push    cx
        mov     cx, [bp+4]
        dec     cx
        mov     si, ax
.m:     add     ax, si
        loop    .m
        pop     cx
.x:     pop     si
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; DrawCentered
;   Purpose : Draw a string centred horizontally
;   Inputs  : [stack] y, string address, colour, scale
;   Outputs : string drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawCentered:
        push    bp
        mov     bp, sp
        push    ax
        push    word [bp+8]             ; address
        push    word [bp+4]             ; scale
        call    StringWidth
        neg     ax
        add     ax, SCREEN_W
        shr     ax, 1
        push    ax                      ; x
        push    word [bp+10]            ; y
        push    word [bp+8]             ; address
        push    word [bp+6]             ; colour
        push    word [bp+4]             ; scale
        call    DrawString
        pop     ax
        pop     bp
        ret     8

; -----------------------------------------------------------------------------
; DrawNumber
;   Purpose : Draw an unsigned 16-bit number with a fixed count of digits (repeated division by 10, digits via the stack)
;   Inputs  : [stack] x, y, value, digits, colour, scale
;   Outputs : number drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawNumber:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, cx, dx
        mov     ax, [bp+10]             ; value
        mov     cx, [bp+8]              ; digits
        mov     bx, 10
.div:   xor     dx, dx
        div     bx
        push    dx                      ; remainder = next digit (least first)
        loop    .div
        mov     bx, [bp+14]             ; running x
        mov     cx, [bp+8]
.out:   pop     ax
        add     al, '0'
        xor     ah, ah
        push    bx
        push    word [bp+12]
        push    ax
        push    word [bp+6]
        push    word [bp+4]
        call    DrawChar
        mov     ax, [bp+4]
        shl     ax, 3
        add     bx, ax
        loop    .out
        POPR    ax, bx, cx, dx
        pop     bp
        ret     12

; -----------------------------------------------------------------------------
; DrawNumber32
;   Purpose : Draw a 32-bit number (two-step DIV) with a fixed count of digits
;   Inputs  : [stack] x, y, low word, high word, digits, colour
;   Outputs : number drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawNumber32:
        push    bp
        mov     bp, sp
        sub     sp, 4
        PUSHR   ax, bx, cx, dx
        mov     ax, [bp+10]             ; low word
        mov     [bp-2], ax
        mov     ax, [bp+8]              ; high word
        mov     [bp-4], ax
        mov     cx, [bp+6]              ; digits
        mov     bx, 10
.div:   xor     dx, dx                  ; 32 / 16 bit division in two steps
        mov     ax, [bp-4]
        div     bx                      ; high / 10 -> quotient, remainder in DX
        mov     [bp-4], ax
        mov     ax, [bp-2]
        div     bx                      ; (remainder:low) / 10
        mov     [bp-2], ax
        push    dx                      ; digit
        loop    .div
        mov     bx, [bp+14]
        mov     cx, [bp+6]
.out:   pop     ax
        add     al, '0'
        xor     ah, ah
        push    bx
        push    word [bp+12]
        push    ax
        push    word [bp+4]
        push    1
        call    DrawChar
        add     bx, 8
        loop    .out
        POPR    ax, bx, cx, dx
        mov     sp, bp
        pop     bp
        ret     12


; ==============================================================================
;  Module 13 : SCORE, LIVES, COINS
; ==============================================================================

; -----------------------------------------------------------------------------
; AddScore
;   Purpose : Add points to the 32-bit score with ADD/ADC and clamp to 999999
;   Inputs  : [stack] points
;   Outputs : [score_lo], [score_hi]
;   Changes : none
; -----------------------------------------------------------------------------
AddScore:
        push    bp
        mov     bp, sp
        push    ax
        mov     ax, [bp+4]
        add     [score_lo], ax
        adc     word [score_hi], 0
        cmp     word [score_hi], 0Fh    ; 999999 = 000F423Fh
        jb      .ok
        ja      .clamp
        cmp     word [score_lo], 423Fh
        jbe     .ok
.clamp: mov     word [score_hi], 0Fh
        mov     word [score_lo], 423Fh
.ok:    pop     ax
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; AddLife
;   Purpose : One extra life, capped at 99
;   Inputs  : none
;   Outputs : [lives]
;   Changes : flags only
; -----------------------------------------------------------------------------
AddLife:
        cmp     word [lives], MAX_LIVES
        jae     .x
        inc     word [lives]
.x:     ret

; -----------------------------------------------------------------------------
; GiveCoin
;   Purpose : Collect a coin: +200 points, coin counter +1, 100 coins = extra life
;   Inputs  : none
;   Outputs : [coins], score, [lives]
;   Changes : none
; -----------------------------------------------------------------------------
GiveCoin:
        push    200
        call    AddScore
        inc     word [coins]
        cmp     word [coins], 100
        jb      .x
        mov     word [coins], 0
        call    AddLife
.x:     push    1600
        push    3
        call    Beep
        ret

; -----------------------------------------------------------------------------
; Beep
;   Purpose : Start a PC speaker tone that UpdateSound switches off after a few frames
;   Inputs  : [stack] PIT divisor, frames
;   Outputs : speaker on
;   Changes : none
; -----------------------------------------------------------------------------
Beep:
        push    bp
        mov     bp, sp
        push    ax
        mov     al, 0B6h
        out     43h, al
        mov     ax, [bp+6]
        out     42h, al
        mov     al, ah
        out     42h, al
        in      al, 61h
        or      al, 3
        out     61h, al
        mov     ax, [bp+4]
        mov     [snd_timer], al
        pop     ax
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; UpdateSound
;   Purpose : Count the tone timer down and turn the speaker off at zero
;   Inputs  : none
;   Outputs : speaker
;   Changes : none
; -----------------------------------------------------------------------------
UpdateSound:
        cmp     byte [snd_timer], 0
        je      .x
        dec     byte [snd_timer]
        jnz     .x
        push    ax
        in      al, 61h
        and     al, 0FCh
        out     61h, al
        pop     ax
.x:     ret

; ==============================================================================
;  Module 9 : PLAYER MOVEMENT AND PHYSICS
;  hero_x/hero_y = whole pixels (word) + fraction byte; velocities 8.8 signed
; ==============================================================================

; -----------------------------------------------------------------------------
; HeroHeight
;   Purpose : Height of Mario in pixels
;   Inputs  : none
;   Outputs : AX = 16 (Small) or 32 (Super)
;   Changes : AX
; -----------------------------------------------------------------------------
HeroHeight:
        mov     ax, 16
        cmp     byte [hero_form], 0
        je      .x
        mov     ax, 32
.x:     ret

; -----------------------------------------------------------------------------
; BoxSolid
;   Purpose : Is any tile on a vertical line (top, middle, bottom of Mario's body) solid?
;   Inputs  : [stack] px, y top, height
;   Outputs : AL = 1 if solid
;   Changes : AX
; -----------------------------------------------------------------------------
BoxSolid:
        push    bp
        mov     bp, sp
        PUSHR   bx, cx
        mov     bx, [bp+6]              ; ytop
        push    word [bp+8]
        push    bx
        call    SolidAt
        test    al, al
        jnz     .out
        cmp     word [bp+4], 32
        jne     .bot
        mov     ax, bx
        add     ax, 16
        push    word [bp+8]
        push    ax
        call    SolidAt
        test    al, al
        jnz     .out
.bot:   mov     ax, bx
        add     ax, [bp+4]
        dec     ax
        push    word [bp+8]
        push    ax
        call    SolidAt
.out:   POPR    bx, cx
        pop     bp
        ret     6

; -----------------------------------------------------------------------------
; UpdateHero
;   Purpose : Frame step 3: keys, acceleration, friction, jump, gravity, movement and tile collision
;   Inputs  : none (keytab, hero variables)
;   Outputs : hero_* variables updated
;   Changes : none
; -----------------------------------------------------------------------------
UpdateHero:
        pusha
        ; ---------- horizontal input ----------
        xor     bx, bx                  ; -1 left, 0 none, +1 right
        cmp     byte [keytab+SC_RIGHT], 0
        je      .nr
        inc     bx
.nr:    cmp     byte [keytab+SC_LEFT], 0
        je      .nl
        dec     bx
.nl:    mov     dx, WALK_MAX
        cmp     byte [keytab+SC_LSHIFT], 0
        jne     .run
        cmp     byte [keytab+SC_RSHIFT], 0
        je      .mx
.run:   mov     dx, RUN_MAX
.mx:    mov     di, dx
        neg     di                      ; DI = -max
        mov     ax, [hero_vx]
        test    bx, bx
        jz      .friction
        js      .left
        ; ----- right key -----
        mov     byte [hero_face], 0
        test    ax, ax
        jns     .accr
        add     ax, BRAKE               ; moving left: brake harder
        jmp     .store
.accr:  cmp     ax, dx
        jge     .overr
        add     ax, ACCEL
        cmp     ax, dx
        jle     .store
        mov     ax, dx
        jmp     .store
.overr: sub     ax, FRICTION            ; faster than the limit: slow down
        cmp     ax, dx
        jge     .store
        mov     ax, dx
        jmp     .store
.left:  mov     byte [hero_face], 1
        test    ax, ax
        jle     .accl
        sub     ax, BRAKE
        jmp     .store
.accl:  cmp     ax, di
        jle     .overl
        sub     ax, ACCEL
        cmp     ax, di
        jge     .store
        mov     ax, di
        jmp     .store
.overl: add     ax, FRICTION
        cmp     ax, di
        jle     .store
        mov     ax, di
        jmp     .store
.friction:
        cmp     byte [hero_ground], 0   ; friction only on the ground
        je      .store
        test    ax, ax
        jg      .frp
        jl      .frn
        jmp     .store
.frp:   sub     ax, FRICTION
        jns     .store
        xor     ax, ax
        jmp     .store
.frn:   add     ax, FRICTION
        js      .store
        xor     ax, ax
.store: mov     [hero_vx], ax
        ; ---------- jump / variable jump height ----------
        cmp     byte [keytab+SC_SPACE], 0
        je      .nojump
        cmp     byte [hero_ground], 0   ; only from solid ground: no double jump
        je      .jdone
        cmp     byte [hero_latch], 0    ; must release Space between jumps
        jne     .jdone
        mov     word [hero_vy], -JUMP_V
        mov     byte [hero_ground], 0
        mov     byte [hero_latch], 1
        push    1100
        push    3
        call    Beep
        jmp     short .jdone
.nojump:
        mov     byte [hero_latch], 0
        cmp     word [hero_vy], -JUMP_CUT   ; rising faster than the cut-off?
        jge     .jdone
        mov     word [hero_vy], -JUMP_CUT
.jdone:
        ; ---------- gravity ----------
        mov     ax, [hero_vy]
        add     ax, GRAVITY
        cmp     ax, FALL_MAX
        jle     .gok
        mov     ax, FALL_MAX
.gok:   mov     [hero_vy], ax
        call    HeroHeight
        add     ax, [hero_y]
        mov     [hero_prevfeet], ax     ; feet position before this move
        ; ---------- move horizontally (24-bit position) ----------
        mov     al, [hero_vx]
        add     [hero_xf], al
        mov     al, [hero_vx+1]
        cbw
        adc     [hero_x], ax
        cmp     word [hero_x], HERO_MAXX    ; right end of the level
        jle     .xr
        mov     word [hero_x], HERO_MAXX
        mov     word [hero_vx], 0
.xr:    call    HeroHeight
        mov     si, ax                  ; SI = height
        mov     ax, [hero_vx]
        test    ax, ax
        jz      .xdone
        js      .xleft
        mov     ax, [hero_x]            ; wall on the right?
        add     ax, 13
        push    ax
        push    word [hero_y]
        push    si
        call    BoxSolid
        test    al, al
        jz      .xdone
        mov     ax, [hero_x]
        add     ax, 13
        and     ax, 0FFF0h
        sub     ax, 14
        mov     [hero_x], ax
        jmp     short .xstop
.xleft: mov     ax, [hero_x]            ; wall on the left?
        add     ax, 2
        push    ax
        push    word [hero_y]
        push    si
        call    BoxSolid
        test    al, al
        jz      .xdone
        mov     ax, [hero_x]
        add     ax, 2
        and     ax, 0FFF0h
        add     ax, 16-2
        mov     [hero_x], ax
.xstop: mov     byte [hero_xf], 0
        mov     word [hero_vx], 0
.xdone:
        ; ---------- move vertically ----------
        mov     al, [hero_vy]
        add     [hero_yf], al
        mov     al, [hero_vy+1]
        cbw
        adc     [hero_y], ax
        mov     ax, [hero_vy]
        test    ax, ax
        jz      .ground
        js      .rising
        ; falling: did the feet enter a solid tile?
        mov     ax, [hero_y]
        add     ax, si
        dec     ax                      ; last pixel row of the body
        mov     bx, ax
        mov     cx, [hero_x]
        add     cx, 2
        push    cx
        push    bx
        call    SolidAt
        test    al, al
        jnz     .land
        mov     cx, [hero_x]
        add     cx, 13
        push    cx
        push    bx
        call    SolidAt
        test    al, al
        jz      .ground
.land:  and     bx, 0FFF0h
        sub     bx, si
        mov     [hero_y], bx            ; stand on top of the tile
        mov     word [hero_vy], 0
        mov     byte [hero_yf], 0
        jmp     short .ground
.rising:                                ; head hits a solid tile?
        mov     bx, [hero_y]
        mov     cx, [hero_x]
        add     cx, 2
        push    cx
        push    bx
        call    SolidAt
        test    al, al
        jnz     .bump
        mov     cx, [hero_x]
        add     cx, 13
        push    cx
        push    bx
        call    SolidAt
        test    al, al
        jz      .ground
.bump:  mov     cx, [hero_x]            ; tile under the horizontal centre of the head
        add     cx, 8
        push    cx
        push    bx
        call    GetTile
        cmp     al, T_BRICK
        jb      .nobl
        cmp     al, T_QMUSH
        ja      .nobl
        mov     ax, [hero_x]            ; trigger the block
        add     ax, 8
        shr     ax, 4
        mov     cx, bx
        shr     cx, 4
        push    ax
        push    cx
        call    HitBlock
.nobl:  mov     ax, [hero_y]
        and     ax, 0FFF0h
        add     ax, 16
        mov     [hero_y], ax            ; head just under the tile
        mov     word [hero_vy], 0
        mov     byte [hero_yf], 0
.ground:                                ; ground probe: solid tile just below the feet?
        mov     byte [hero_ground], 0
        cmp     word [hero_vy], 0
        jl      .pose
        mov     bx, [hero_y]
        add     bx, si
        mov     cx, [hero_x]
        add     cx, 2
        push    cx
        push    bx
        call    SolidAt
        test    al, al
        jnz     .gnd
        mov     cx, [hero_x]
        add     cx, 13
        push    cx
        push    bx
        call    SolidAt
        test    al, al
        jz      .pose
.gnd:   mov     byte [hero_ground], 1
        mov     word [hero_vy], 0
        mov     byte [hero_yf], 0
        mov     byte [hero_chain], 0    ; landing resets the stomp chain
.pose:  popa
        ret

; -----------------------------------------------------------------------------
; GrowHero
;   Purpose : Small -> Super; the feet stay where they are
;   Inputs  : none
;   Outputs : hero_form, hero_hp, hero_y
;   Changes : flags only
; -----------------------------------------------------------------------------
GrowHero:
        cmp     byte [hero_form], 0
        jne     .x
        mov     byte [hero_form], 1
        mov     byte [hero_hp], 2
        sub     word [hero_y], 16
.x:     ret

; -----------------------------------------------------------------------------
; HeroHurt
;   Purpose : Damage rules: ignored while invulnerable; Super shrinks (2 s invulnerable), Small dies
;   Inputs  : none
;   Outputs : hero_form / state
;   Changes : none
; -----------------------------------------------------------------------------
HeroHurt:
        cmp     byte [hero_invuln], 0
        jne     .x
        cmp     byte [hero_form], 0
        je      .die
        mov     byte [hero_form], 0     ; Super -> Small, 2 s invulnerable
        mov     byte [hero_hp], 1
        add     word [hero_y], 16
        mov     byte [hero_invuln], INVULN_FRAMES
        push    200
        push    8
        call    Beep
.x:     ret
.die:   push    0
        call    StartDying
        ret

; -----------------------------------------------------------------------------
; StartDying
;   Purpose : Begin the death sequence (hop up for enemy/clock deaths, plain fall for pits)
;   Inputs  : [stack] 1 = pit, 0 = other
;   Outputs : state = DYING, die_timer, hero_vy
;   Changes : none
; -----------------------------------------------------------------------------
StartDying:
        push    bp
        mov     bp, sp
        cmp     byte [state], ST_PLAYING
        jne     .x                      ; only once
        push    ST_DYING
        call    ChangeState
        mov     word [die_timer], 45
        mov     word [hero_vx], 0
        mov     byte [hero_invuln], 0
        cmp     word [bp+4], 0
        jne     .pit
        mov     word [hero_vy], -0600h  ; hop up about 48 pixels
        mov     word [die_timer], 45
        jmp     short .snd
.pit:   mov     word [die_timer], 36
.snd:   push    6000
        push    10
        call    Beep
.x:     pop     bp
        ret     2

; -----------------------------------------------------------------------------
; StartWin
;   Purpose : Mario touched the flag pole: flag points by height, enter the WIN state
;   Inputs  : none
;   Outputs : score, state = WIN
;   Changes : none
; -----------------------------------------------------------------------------
StartWin:
        pusha
        push    ST_WIN
        call    ChangeState
        mov     byte [win_phase], 0
        mov     word [win_timer], 0
        mov     word [hero_vx], 0
        mov     word [hero_vy], 0
        mov     word [flag_y], 36
        mov     word [hero_x], POLE_X-10        ; hug the pole
        mov     byte [hero_face], 0
        ; flag points depend on the map row of Mario's feet
        call    HeroHeight
        add     ax, [hero_y]
        dec     ax
        shr     ax, 4                   ; feet row
        mov     bx, 5000
        cmp     ax, 3
        jbe     .pts
        mov     bx, 2000
        cmp     ax, 4
        je      .pts
        mov     bx, 800
        cmp     ax, 5
        je      .pts
        mov     bx, 400
        cmp     ax, 7
        jbe     .pts
        mov     bx, 100
.pts:   push    bx
        call    AddScore
        push    900
        push    12
        call    Beep
        popa
        ret

; ==============================================================================
;  Module 10 : COLLISION - rectangle overlap
; ==============================================================================

; -----------------------------------------------------------------------------
; RectOverlap
;   Purpose : Axis-aligned rectangle overlap test
;   Inputs  : [stack] x1,y1,w1,h1, x2,y2,w2,h2
;   Outputs : AL = 1 if they overlap
;   Changes : AX
; -----------------------------------------------------------------------------
RectOverlap:
        push    bp
        mov     bp, sp
        push    bx
        mov     ax, [bp+10]             ; x2
        add     ax, [bp+6]              ; x2+w2
        cmp     [bp+18], ax             ; x1 < x2+w2 ?
        jge     .no
        mov     ax, [bp+18]
        add     ax, [bp+14]             ; x1+w1
        cmp     [bp+10], ax             ; x2 < x1+w1 ?
        jge     .no
        mov     ax, [bp+8]
        add     ax, [bp+4]              ; y2+h2
        cmp     [bp+16], ax
        jge     .no
        mov     ax, [bp+16]
        add     ax, [bp+12]             ; y1+h1
        cmp     [bp+8], ax
        jge     .no
        mov     ax, 1
        jmp     short .x
.no:    xor     ax, ax
.x:     pop     bx
        pop     bp
        ret     16

; -----------------------------------------------------------------------------
; EnemyOverlap
;   Purpose : Overlap test between two enemy records using shrunken 12x14 boxes
;   Inputs  : [stack] record A, record B
;   Outputs : AL = 1 if they overlap
;   Changes : AX
; -----------------------------------------------------------------------------
EnemyOverlap:
        push    bp
        mov     bp, sp
        PUSHR   bx, si
        mov     bx, [bp+6]
        mov     si, [bp+4]
        mov     ax, [bx+E_X]
        add     ax, 2
        push    ax
        mov     ax, [bx+E_Y]
        add     ax, 2
        push    ax
        push    12
        push    14
        mov     ax, [si+E_X]
        add     ax, 2
        push    ax
        mov     ax, [si+E_Y]
        add     ax, 2
        push    ax
        push    12
        push    14
        call    RectOverlap
        POPR    bx, si
        pop     bp
        ret     4

; ==============================================================================
;  Module 12 : BLOCKS, COINS, MUSHROOM
; ==============================================================================

; -----------------------------------------------------------------------------
; HitBlock
;   Purpose : Mario's head hit a block: break brick (Super), release coin or mushroom
;   Inputs  : [stack] column, row
;   Outputs : map_work, score, enemy table
;   Changes : none
; -----------------------------------------------------------------------------
HitBlock:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, cx
        mov     ax, [bp+6]              ; col
        mov     bx, [bp+4]              ; row
        mov     cx, ax
        shl     cx, 4
        push    cx
        mov     cx, bx
        shl     cx, 4
        push    cx
        call    GetTile
        cmp     al, T_BRICK
        je      .brick
        cmp     al, T_QCOIN
        je      .qcoin
        cmp     al, T_QMUSH
        je      .qmush
        jmp     short .out
.brick: cmp     byte [hero_form], 0
        je      .bump                   ; Small Mario: the brick stays
        push    word [bp+6]
        push    word [bp+4]
        push    T_SKY
        call    SetTile
        push    50
        call    AddScore
        push    300
        push    4
        call    Beep
        jmp     short .out
.bump:  push    2500
        push    2
        call    Beep
        jmp     short .out
.qcoin: push    word [bp+6]
        push    word [bp+4]
        push    T_EMPTY
        call    SetTile
        call    GiveCoin
        mov     ax, [bp+6]
        shl     ax, 4
        mov     bx, [bp+4]
        shl     bx, 4
        sub     bx, 16
        push    ax
        push    bx
        call    SpawnFx
        jmp     short .out
.qmush: push    word [bp+6]
        push    word [bp+4]
        push    T_EMPTY
        call    SetTile
        mov     ax, [bp+6]
        shl     ax, 4
        mov     bx, [bp+4]
        shl     bx, 4
        sub     bx, 16
        push    ax
        push    bx
        call    SpawnMushroom
        push    1900
        push    4
        call    Beep
.out:   POPR    ax, bx, cx
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; SpawnFx
;   Purpose : Start a coin pop-up effect above a block
;   Inputs  : [stack] x, y
;   Outputs : first free fx slot filled
;   Changes : none
; -----------------------------------------------------------------------------
SpawnFx:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx
        xor     bx, bx
.f:     cmp     byte [fx_t+bx], 0
        je      .use
        inc     bx
        cmp     bx, 4
        jb      .f
        jmp     short .x
.use:   mov     byte [fx_t+bx], 18
        shl     bx, 1
        mov     ax, [bp+6]
        mov     [fx_x+bx], ax
        mov     ax, [bp+4]
        mov     [fx_y+bx], ax
.x:     POPR    ax, bx
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; UpdateFx
;   Purpose : Move the pop-up coins up and age them
;   Inputs  : none
;   Outputs : fx tables
;   Changes : none
; -----------------------------------------------------------------------------
UpdateFx:
        pusha
        xor     bx, bx
.l:     cmp     byte [fx_t+bx], 0
        je      .n
        dec     byte [fx_t+bx]
        mov     si, bx
        shl     si, 1
        sub     word [fx_y+si], 3
.n:     inc     bx
        cmp     bx, 4
        jb      .l
        popa
        ret

; -----------------------------------------------------------------------------
; SpawnMushroom
;   Purpose : Put a walking mushroom into the first free enemy record
;   Inputs  : [stack] x, y
;   Outputs : enemy table
;   Changes : none
; -----------------------------------------------------------------------------
SpawnMushroom:
        push    bp
        mov     bp, sp
        PUSHR   ax, cx, di
        mov     di, enemies
        mov     cx, E_COUNT
.f:     cmp     byte [di+E_TYPE], 0
        je      .use
        add     di, E_SIZE
        loop    .f
        jmp     short .x
.use:   mov     byte [di+E_TYPE], ET_MUSH
        mov     byte [di+E_STATE], ES_WALK
        mov     ax, [bp+6]
        mov     [di+E_X], ax
        mov     ax, [bp+4]
        mov     [di+E_Y], ax
        mov     word [di+E_SPEED], SPEED_MUSH
        mov     byte [di+E_DIR], 1
        mov     byte [di+E_TIMER], 0
        mov     byte [di+E_XF], 0
        mov     byte [di+E_YF], 0
        mov     word [di+E_VY], 0
        mov     byte [di+E_ANIM], 0
        mov     byte [di+E_GROUND], 1
.x:     POPR    ax, cx, di
        pop     bp
        ret     4

; -----------------------------------------------------------------------------
; CollectCoins
;   Purpose : Collect every coin tile touched by Mario's box
;   Inputs  : none
;   Outputs : map_work, score, coins
;   Changes : none
; -----------------------------------------------------------------------------
CollectCoins:
        pusha
        mov     ax, [hero_x]
        add     ax, 2
        sar     ax, 4
        mov     si, ax                  ; first column
        mov     ax, [hero_x]
        add     ax, 13
        sar     ax, 4
        mov     di, ax                  ; last column
        mov     ax, [hero_y]
        sar     ax, 4
        test    ax, ax
        jns     .r0
        xor     ax, ax
.r0:    mov     bx, ax                  ; first row
        call    HeroHeight
        add     ax, [hero_y]
        dec     ax
        sar     ax, 4
        cmp     ax, MAP_H-1
        jle     .r1
        mov     ax, MAP_H-1
.r1:    mov     dx, ax                  ; last row
.row:   cmp     bx, dx
        jg      .done
        mov     cx, si
.col:   cmp     cx, di
        jg      .nextrow
        mov     ax, cx
        shl     ax, 4
        push    ax
        mov     ax, bx
        shl     ax, 4
        push    ax
        call    GetTile
        cmp     al, T_COIN
        jne     .nc
        push    cx
        push    bx
        push    T_SKY
        call    SetTile
        call    GiveCoin
.nc:    inc     cx
        jmp     short .col
.nextrow:
        inc     bx
        jmp     short .row
.done:  popa
        ret


; ==============================================================================
;  Module 11 : ENEMIES AND SHELLS  (table of 16-byte records, indexed access)
; ==============================================================================

; -----------------------------------------------------------------------------
; EntityWall
;   Purpose : If the tile ahead of a walking/sliding entity is solid: snap to the wall and turn round
;   Inputs  : [stack] record pointer
;   Outputs : record changed
;   Changes : none
; -----------------------------------------------------------------------------
EntityWall:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, si
        mov     si, [bp+4]
        mov     ax, [si+E_X]
        cmp     byte [si+E_DIR], 0
        jl      .l
        add     ax, 15                  ; right edge
.l:     mov     bx, [si+E_Y]
        add     bx, 8
        push    ax
        push    bx
        mov     bx, ax                  ; keep px
        call    SolidAt
        test    al, al
        jz      .x
        and     bx, 0FFF0h
        cmp     byte [si+E_DIR], 0
        jl      .snapl
        sub     bx, 16                  ; wall on the right
        jmp     short .set
.snapl: add     bx, 16                  ; wall on the left
.set:   mov     [si+E_X], bx
        mov     byte [si+E_XF], 0
        neg     byte [si+E_DIR]         ; turn around
.x:     POPR    ax, bx, si
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; EntityGravity
;   Purpose : Gravity and landing for one entity; removes it when it falls below the map
;   Inputs  : [stack] record pointer
;   Outputs : record changed
;   Changes : none
; -----------------------------------------------------------------------------
EntityGravity:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, cx, si
        mov     si, [bp+4]
        mov     bx, [si+E_Y]
        add     bx, 16                  ; pixel row just under the feet
        mov     ax, [si+E_X]
        add     ax, 3
        push    ax
        push    bx
        call    SolidAt
        test    al, al
        jnz     .stand
        mov     ax, [si+E_X]
        add     ax, 12
        push    ax
        push    bx
        call    SolidAt
        test    al, al
        jnz     .stand
        mov     byte [si+E_GROUND], 0   ; in the air: accelerate downwards
        mov     ax, [si+E_VY]
        add     ax, ENT_GRAVITY
        cmp     ax, 0600h
        jle     .vok
        mov     ax, 0600h
.vok:   mov     [si+E_VY], ax
        mov     al, [si+E_VY]
        add     [si+E_YF], al
        mov     al, [si+E_VY+1]
        cbw
        adc     [si+E_Y], ax
        mov     bx, [si+E_Y]
        add     bx, 15                  ; last pixel row of the body
        mov     ax, [si+E_X]
        add     ax, 3
        push    ax
        push    bx
        call    SolidAt
        test    al, al
        jnz     .land
        mov     ax, [si+E_X]
        add     ax, 12
        push    ax
        push    bx
        call    SolidAt
        test    al, al
        jz      .chk
.land:  and     bx, 0FFF0h
        sub     bx, 16
        mov     [si+E_Y], bx
        mov     word [si+E_VY], 0
        mov     byte [si+E_YF], 0
        mov     byte [si+E_GROUND], 1
        jmp     short .chk
.stand: mov     byte [si+E_GROUND], 1
        mov     word [si+E_VY], 0
        mov     byte [si+E_YF], 0
.chk:   cmp     word [si+E_Y], SCREEN_H ; fell below the map
        jl      .x
        mov     byte [si+E_TYPE], ET_NONE
.x:     POPR    ax, bx, cx, si
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; EnemyMoveX
;   Purpose : Move an entity horizontally by its 8.8 speed in its facing direction
;   Inputs  : [stack] record pointer
;   Outputs : E_X, E_XF
;   Changes : none
; -----------------------------------------------------------------------------
EnemyMoveX:
        push    bp
        mov     bp, sp
        PUSHR   ax, si
        mov     si, [bp+4]
        mov     ax, [si+E_SPEED]
        cmp     byte [si+E_DIR], 0
        jl      .l
        add     [si+E_XF], al
        mov     al, ah
        mov     ah, 0
        adc     [si+E_X], ax
        jmp     short .x
.l:     sub     [si+E_XF], al
        mov     al, ah
        mov     ah, 0
        sbb     [si+E_X], ax
.x:     POPR    ax, si
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; EnemyUpdate
;   Purpose : One frame of one record: wake up, walk, flatten, shell states, removal
;   Inputs  : [stack] record pointer
;   Outputs : record changed
;   Changes : none
; -----------------------------------------------------------------------------
EnemyUpdate:
        push    bp
        mov     bp, sp
        pusha
        mov     si, [bp+4]
        mov     ax, [si+E_X]
        sub     ax, [camera_x]          ; screen position
        cmp     ax, -32
        jl      .remove                 ; left behind the camera
        cmp     byte [si+E_STATE], ES_IDLE
        jne     .active
        cmp     ax, SCREEN_W+TILE       ; wakes up one tile before the screen
        jge     .done
        mov     byte [si+E_STATE], ES_WALK
.active:
        mov     al, [si+E_STATE]
        cmp     al, ES_FLAT
        je      .flat
        cmp     al, ES_SHELL
        je      .shell
        cmp     al, ES_SLIDE
        je      .slide
        ; ---- walking (Goomba, Koopa, mushroom) ----
        cmp     byte [si+E_TYPE], ET_KOOPA
        jne     .move
        cmp     byte [si+E_GROUND], 0
        je      .move
        mov     ax, [si+E_X]            ; Koopa turns at platform edges
        cmp     byte [si+E_DIR], 0
        jl      .al
        add     ax, 16
        jmp     short .ac
.al:    dec     ax
.ac:    mov     bx, [si+E_Y]
        add     bx, 16
        push    ax
        push    bx
        call    SolidAt
        test    al, al
        jnz     .move
        neg     byte [si+E_DIR]
        jmp     short .grav
.move:  push    si
        call    EnemyMoveX
        push    si
        call    EntityWall
.grav:  push    si
        call    EntityGravity
        jmp     short .done
.flat:  dec     byte [si+E_TIMER]       ; flattened Goomba disappears after ~1 s
        jnz     .done
.remove:
        mov     byte [si+E_TYPE], ET_NONE
        jmp     short .done
.shell: cmp     byte [si+E_TIMER], 0
        je      .sg
        dec     byte [si+E_TIMER]
.sg:    push    si
        call    EntityGravity
        jmp     short .done
.slide: cmp     byte [si+E_TIMER], 0
        je      .sm
        dec     byte [si+E_TIMER]
.sm:    push    si
        call    EnemyMoveX
        push    si
        call    EntityWall              ; bounces off walls
        push    si
        call    EntityGravity
.done:  popa
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; UpdateEnemies
;   Purpose : Frame step 4: update every active record, then run EnemyInteractions
;   Inputs  : none
;   Outputs : enemy table
;   Changes : none
; -----------------------------------------------------------------------------
UpdateEnemies:
        pusha
        mov     si, enemies
        mov     cx, E_COUNT
.l:     cmp     byte [si+E_TYPE], ET_NONE
        je      .n
        push    si
        call    EnemyUpdate
.n:     add     si, E_SIZE
        loop    .l
        call    EnemyInteractions
        popa
        ret

; -----------------------------------------------------------------------------
; EnemyInteractions
;   Purpose : Sliding shells remove what they touch (+500); walkers turn when they bump another walker
;   Inputs  : none
;   Outputs : enemy table, score
;   Changes : none
; -----------------------------------------------------------------------------
EnemyInteractions:
        pusha
        mov     si, enemies
        mov     cx, E_COUNT
.i:     push    cx
        mov     al, [si+E_TYPE]
        cmp     al, ET_GOOMBA
        je      .ok
        cmp     al, ET_KOOPA
        jne     .ni
.ok:    mov     al, [si+E_STATE]
        cmp     al, ES_WALK
        je      .go
        cmp     al, ES_SLIDE
        jne     .ni
.go:    mov     di, enemies
        mov     dx, E_COUNT
.j:     cmp     di, si
        je      .nj
        mov     al, [di+E_TYPE]
        cmp     al, ET_GOOMBA
        je      .jok
        cmp     al, ET_KOOPA
        jne     .nj
.jok:   mov     al, [di+E_STATE]
        cmp     al, ES_IDLE
        je      .nj
        cmp     al, ES_FLAT
        je      .nj
        push    si
        push    di
        call    EnemyOverlap
        test    al, al
        jz      .nj
        cmp     byte [si+E_STATE], ES_SLIDE
        jne     .turn
        mov     byte [di+E_TYPE], ET_NONE   ; the sliding shell removes it
        push    500
        call    AddScore
        push    700
        push    3
        call    Beep
        jmp     short .nj
.turn:  mov     ax, [di+E_X]            ; turn only if the other one is ahead
        sub     ax, [si+E_X]
        cmp     byte [si+E_DIR], 0
        jl      .tl
        cmp     ax, 0
        jle     .nj
        neg     byte [si+E_DIR]
        jmp     short .nj
.tl:    cmp     ax, 0
        jge     .nj
        neg     byte [si+E_DIR]
.nj:    add     di, E_SIZE
        dec     dx
        jnz     .j
.ni:    pop     cx
        add     si, E_SIZE
        dec     cx
        jz      .fin
        jmp     .i
.fin:   popa
        ret

; -----------------------------------------------------------------------------
; StompScore
;   Purpose : Award the next value of the stomp chain (100..8000, 11th = 1-UP)
;   Inputs  : none (hero_chain)
;   Outputs : score / lives, hero_chain
;   Changes : none
; -----------------------------------------------------------------------------
StompScore:
        pusha
        mov     al, [hero_chain]
        cmp     al, 10
        jae     .up
        xor     ah, ah
        mov     bx, ax
        shl     bx, 1
        push    word [chain_pts+bx]
        call    AddScore
        jmp     short .inc
.up:    call    AddLife
.inc:   cmp     byte [hero_chain], 255
        je      .x
        inc     byte [hero_chain]
.x:     push    500
        push    3
        call    Beep
        popa
        ret

; -----------------------------------------------------------------------------
; HeroBounce
;   Purpose : Mario bounces off a stomped enemy (higher with Space held)
;   Inputs  : none
;   Outputs : hero_vy, hero_ground
;   Changes : flags only
; -----------------------------------------------------------------------------
HeroBounce:
        mov     word [hero_vy], -BOUNCE_LO
        cmp     byte [keytab+SC_SPACE], 0
        je      .x
        mov     word [hero_vy], -BOUNCE_HI
.x:     mov     byte [hero_ground], 0
        ret

; -----------------------------------------------------------------------------
; KickShell
;   Purpose : Kick a stationary shell: +400, slide away from Mario, 8-frame grace time
;   Inputs  : [stack] record pointer
;   Outputs : record changed, score
;   Changes : none
; -----------------------------------------------------------------------------
KickShell:
        push    bp
        mov     bp, sp
        PUSHR   ax, bx, si
        mov     si, [bp+4]
        push    400
        call    AddScore
        mov     byte [si+E_STATE], ES_SLIDE
        mov     word [si+E_SPEED], SPEED_SHELL
        mov     byte [si+E_TIMER], KICK_GRACE
        mov     ax, [hero_x]
        add     ax, 8
        mov     byte [si+E_DIR], 1      ; slide away from Mario
        mov     bx, [si+E_X]
        add     bx, 8
        cmp     ax, bx
        jl      .r
        mov     byte [si+E_DIR], -1
.r:     push    900
        push    3
        call    Beep
        POPR    ax, bx, si
        pop     bp
        ret     2

; -----------------------------------------------------------------------------
; ResolveHeroEntities
;   Purpose : Frame step 5: stomp / hurt / kick / mushroom collection for every active record
;   Inputs  : none
;   Outputs : hero, enemy table, score
;   Changes : none
; -----------------------------------------------------------------------------
ResolveHeroEntities:
        pusha
        mov     si, enemies
        mov     cx, E_COUNT
.l:     push    cx
        cmp     byte [si+E_TYPE], ET_NONE
        je      .n
        mov     al, [si+E_STATE]
        cmp     al, ES_IDLE
        je      .n
        cmp     al, ES_FLAT
        je      .n
        cmp     al, ES_SHELL
        jb      .chk
        cmp     byte [si+E_TIMER], 0    ; shell in its 8-frame grace time
        jne     .n
.chk:   mov     ax, [hero_x]            ; hero box (x+2, y, 12, h)
        add     ax, 2
        push    ax
        push    word [hero_y]
        push    12
        call    HeroHeight
        push    ax
        mov     ax, [si+E_X]            ; entity box (x+2, y+2, 12, 14)
        add     ax, 2
        push    ax
        mov     ax, [si+E_Y]
        add     ax, 2
        push    ax
        push    12
        push    14
        call    RectOverlap
        test    al, al
        jz      .n
        cmp     byte [si+E_TYPE], ET_MUSH
        je      .mush
        ; ---- stomp test: moving down and feet were above the upper half ----
        cmp     word [hero_vy], 0
        jle     .side
        mov     ax, [si+E_Y]
        add     ax, 8
        cmp     [hero_prevfeet], ax
        jg      .side
        cmp     byte [si+E_TYPE], ET_GOOMBA
        jne     .kstomp
        call    StompScore              ; Goomba flattened
        mov     byte [si+E_STATE], ES_FLAT
        mov     byte [si+E_TIMER], FLAT_FRAMES
        call    HeroBounce
        jmp     short .n
.kstomp:
        cmp     byte [si+E_STATE], ES_SHELL
        jne     .kwalk
        push    si                      ; stomp on a stationary shell = kick
        call    KickShell
        call    HeroBounce
        jmp     short .n
.kwalk: call    StompScore              ; walking Koopa or sliding shell
        mov     byte [si+E_STATE], ES_SHELL
        mov     word [si+E_SPEED], 0
        mov     byte [si+E_TIMER], KICK_GRACE
        call    HeroBounce
        jmp     short .n
.side:  cmp     byte [si+E_STATE], ES_SHELL
        jne     .hurt
        push    si                      ; touching a stationary shell kicks it
        call    KickShell
        jmp     short .n
.hurt:  call    HeroHurt
        jmp     short .n
.mush:  push    1000
        call    AddScore
        call    GrowHero
        mov     byte [si+E_TYPE], ET_NONE
        push    800
        push    6
        call    Beep
.n:     pop     cx
        add     si, E_SIZE
        dec     cx
        jnz     .l
        popa
        ret

; ==============================================================================
;  CLOCK, CAMERA, END CONDITIONS
; ==============================================================================

; -----------------------------------------------------------------------------
; UpdateClock
;   Purpose : Frame step 6: one clock unit per real second from timer ticks; invulnerability countdown
;   Inputs  : [elapsed]
;   Outputs : [time_left], [clock_sub], hero_invuln
;   Changes : none
; -----------------------------------------------------------------------------
UpdateClock:
        push    ax
        mov     ax, [elapsed]
        add     [clock_sub], ax
.l:     cmp     word [clock_sub], TICKS_PER_SEC
        jb      .inv
        sub     word [clock_sub], TICKS_PER_SEC
        cmp     word [time_left], 0
        je      .inv
        dec     word [time_left]
        jmp     short .l
.inv:   cmp     byte [hero_invuln], 0
        je      .x
        dec     byte [hero_invuln]
.x:     pop     ax
        ret

; -----------------------------------------------------------------------------
; CheckHeroEnd
;   Purpose : Frame step 7: pit death, time-out death, flag pole contact
;   Inputs  : none
;   Outputs : may change the state
;   Changes : none
; -----------------------------------------------------------------------------
CheckHeroEnd:
        pusha
        cmp     byte [state], ST_PLAYING
        jne     .x
        cmp     word [hero_y], VIEW_H   ; top of Mario below the map: pit
        jl      .t
        push    1
        call    StartDying
        jmp     short .x
.t:     cmp     word [time_left], 0
        jne     .f
        push    0
        call    StartDying
        jmp     short .x
.f:     mov     ax, [hero_x]            ; flag pole hit box
        add     ax, 2
        push    ax
        push    word [hero_y]
        push    12
        call    HeroHeight
        push    ax
        push    POLE_HIT_X
        push    POLE_TOP_Y
        push    POLE_HIT_W
        push    POLE_HIT_H
        call    RectOverlap
        test    al, al
        jz      .x
        call    StartWin
.x:     popa
        ret

; -----------------------------------------------------------------------------
; UpdateCamera
;   Purpose : Frame step 8: follow Mario past mid-screen, clamp, never move back, left wall
;   Inputs  : none
;   Outputs : [camera_x], hero_x
;   Changes : none
; -----------------------------------------------------------------------------
UpdateCamera:
        push    ax
        mov     ax, [hero_x]
        sub     ax, [camera_x]          ; 1. screen_x
        cmp     ax, SCREEN_W/2
        jle     .wall                   ; 2. only follow past the middle
        mov     ax, [hero_x]
        sub     ax, SCREEN_W/2
        cmp     ax, CAM_MAX             ; 3. clamp at the end of the level
        jle     .c
        mov     ax, CAM_MAX
.c:     cmp     ax, [camera_x]          ; 4. never move back
        jle     .wall
        mov     [camera_x], ax
.wall:  mov     ax, [camera_x]          ; 5. invisible wall at the left edge
        cmp     [hero_x], ax
        jge     .x
        mov     [hero_x], ax
        mov     byte [hero_xf], 0
        mov     word [hero_vx], 0
.x:     pop     ax
        ret

; ==============================================================================
;  RESET / NEW GAME  (Module 15)
; ==============================================================================

; -----------------------------------------------------------------------------
; ResetLevel
;   Purpose : Restore map, enemies, mushrooms, clock, camera and Mario (score/lives kept)
;   Inputs  : none
;   Outputs : level variables
;   Changes : none
; -----------------------------------------------------------------------------
ResetLevel:
        pusha
        push    es
        call    ResetMap                ; one block move restores every block/coin
        push    ds
        pop     es
        mov     si, enemy_init
        mov     di, enemies
        mov     cx, E_COUNT*E_SIZE/2
        rep     movsw
        mov     word [hero_x], HERO_START_X
        mov     byte [hero_xf], 0
        mov     word [hero_y], GROUND_Y-16
        mov     byte [hero_yf], 0
        mov     word [hero_vx], 0
        mov     word [hero_vy], 0
        mov     byte [hero_face], 0
        mov     byte [hero_ground], 1
        mov     byte [hero_form], 0
        mov     byte [hero_hp], 1
        mov     byte [hero_invuln], 0
        mov     byte [hero_chain], 0
        mov     byte [hero_latch], 1
        mov     word [camera_x], 0
        mov     word [time_left], START_TIME
        mov     word [clock_sub], 0
        mov     byte [fx_t], 0
        mov     byte [fx_t+1], 0
        mov     byte [fx_t+2], 0
        mov     byte [fx_t+3], 0
        mov     byte [snd_timer], 1
        mov     word [flag_y], 36
        mov     byte [hero_hidden], 0
        pop     es
        popa
        ret

; -----------------------------------------------------------------------------
; NewGame
;   Purpose : Start a new game: score 0, coins 0, 3 lives, then ResetLevel
;   Inputs  : none
;   Outputs : score, coins, lives
;   Changes : none
; -----------------------------------------------------------------------------
NewGame:
        mov     word [score_lo], 0
        mov     word [score_hi], 0
        mov     word [coins], 0
        mov     word [lives], START_LIVES
        call    ResetLevel
        ret


; ==============================================================================
;  RENDERING  (step 9 of the frame order: everything goes into the frame buffer)
; ==============================================================================

; -----------------------------------------------------------------------------
; DrawDecor
;   Purpose : Draw clouds (half camera speed) and bushes from the decor table
;   Inputs  : none
;   Outputs : decoration drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawDecor:
        pusha
        mov     si, decor
.l:     mov     bx, [si]                ; world x
        cmp     bx, 0FFFFh
        je      .x
        mov     di, [si+2]              ; y
        mov     dx, [si+4]              ; bitmap
        mov     ax, [camera_x]
        cmp     di, 100                 ; clouds (high up) move at half speed
        jge     .full
        shr     ax, 1
.full:  sub     bx, ax                  ; screen x
        cmp     bx, -48
        jle     .n
        cmp     bx, SCREEN_W
        jge     .n
        push    bx
        push    di
        push    dx
        push    0
        call    DrawSprite
.n:     add     si, 6
        jmp     short .l
.x:     popa
        ret

; -----------------------------------------------------------------------------
; DrawEntities
;   Purpose : Draw all visible enemies, shells and mushrooms with animation and mirroring
;   Inputs  : none
;   Outputs : entities drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawEntities:
        pusha
        mov     si, enemies
        mov     cx, E_COUNT
.l:     push    cx
        cmp     byte [si+E_TYPE], ET_NONE
        je      .n
        cmp     byte [si+E_STATE], ES_IDLE
        jne     .vis
        cmp     byte [si+E_TYPE], ET_MUSH
        jne     .n
.vis:   mov     ax, [si+E_X]
        sub     ax, [camera_x]
        cmp     ax, -TILE               ; -16 < screen_x < 320
        jle     .n
        cmp     ax, SCREEN_W
        jge     .n
        mov     bx, [si+E_Y]
        xor     dx, dx                  ; flags: mirror when walking left
        cmp     byte [si+E_DIR], 0
        jge     .fl
        mov     dx, 1
.fl:    mov     di, [frame_count]
        shr     di, 3
        and     di, 1                   ; walk animation frame
        cmp     byte [si+E_TYPE], ET_MUSH
        je      .mush
        cmp     byte [si+E_TYPE], ET_KOOPA
        je      .koopa
        mov     bp, gfx_goomba          ; ---- Goomba ----
        cmp     byte [si+E_STATE], ES_FLAT
        jne     .gw
        mov     bp, gfx_goomba_flat
        xor     dx, dx
        jmp     short .draw
.gw:    mov     dx, di                  ; alternate mirroring = walking
        jmp     short .draw
.koopa: cmp     byte [si+E_STATE], ES_WALK
        jne     .shell
        mov     bp, gfx_koopa1
        test    di, di
        jz      .draw
        mov     bp, gfx_koopa2
        jmp     short .draw
.shell: mov     bp, gfx_shell
        xor     dx, dx
        jmp     short .draw
.mush:  mov     bp, gfx_mush
        xor     dx, dx
.draw:  push    ax
        push    bx
        push    bp
        push    dx
        call    DrawSprite
.n:     pop     cx
        add     si, E_SIZE
        dec     cx
        jnz     .l
        popa
        ret

; -----------------------------------------------------------------------------
; HeroSprite
;   Purpose : Pick Mario's bitmap from form (Small/Super) and pose (stand, run1, run2, jump)
;   Inputs  : none
;   Outputs : AX = bitmap address
;   Changes : AX
; -----------------------------------------------------------------------------
HeroSprite:
        push    bx
        xor     bx, bx                  ; pose: 0 stand, 1 run1, 2 run2, 3 jump
        cmp     byte [hero_ground], 0
        je      .air
        cmp     word [hero_vx], 0
        je      .st
        mov     bx, 1                   ; running: alternate two frames
        mov     ax, [frame_count]
        test    ax, 4
        jz      .st
        mov     bx, 2
        jmp     short .st
.air:   mov     bx, 3
.st:    shl     bx, 1
        cmp     byte [hero_form], 0
        jne     .sup
        mov     ax, [small_tab+bx]
        jmp     short .x
.sup:   mov     ax, [super_tab+bx]
.x:     pop     bx
        ret

; -----------------------------------------------------------------------------
; DrawHero
;   Purpose : Draw Mario (mirrored when facing left, blinking while invulnerable)
;   Inputs  : none
;   Outputs : Mario drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawHero:
        pusha
        cmp     byte [hero_hidden], 0
        jne     .x
        cmp     byte [hero_invuln], 0
        je      .d
        test    byte [frame_count], 1
        jz      .x
.d:     call    HeroSprite
        mov     si, ax
        mov     ax, [hero_x]
        sub     ax, [camera_x]
        xor     dx, dx
        cmp     byte [hero_face], 0
        je      .p
        mov     dx, 1
.p:     push    ax
        push    word [hero_y]
        push    si
        push    dx
        call    DrawSprite
.x:     popa
        ret

; -----------------------------------------------------------------------------
; DrawFxAndFlag
;   Purpose : Draw popping coins and the flag cloth on the pole
;   Inputs  : none
;   Outputs : drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawFxAndFlag:
        pusha
        xor     bx, bx
.l:     cmp     byte [fx_t+bx], 0
        je      .n
        mov     si, bx
        shl     si, 1
        mov     ax, [fx_x+si]
        sub     ax, [camera_x]
        push    ax
        push    word [fx_y+si]
        push    gfx_coin
        push    0
        call    DrawSprite
.n:     inc     bx
        cmp     bx, 4
        jb      .l
        mov     ax, POLE_X-8            ; flag cloth hangs left of the pole
        sub     ax, [camera_x]
        push    ax
        push    word [flag_y]
        push    gfx_flag
        push    0
        call    DrawSprite
        popa
        ret

; -----------------------------------------------------------------------------
; DrawHUD
;   Purpose : Draw SCORE, COINS, WORLD, TIME, LIVES and the two HEALTH hearts
;   Inputs  : none
;   Outputs : HUD drawn
;   Changes : none
; -----------------------------------------------------------------------------
DrawHUD:
        pusha
        push    8
        push    0
        push    str_score
        push    C_WHITE
        push    1
        call    DrawString
        push    8
        push    8
        push    word [score_lo]
        push    word [score_hi]
        push    6
        push    C_WHITE
        call    DrawNumber32
        push    72
        push    0
        push    str_coins
        push    C_WHITE
        push    1
        call    DrawString
        push    72
        push    8
        push    'x'
        push    C_WHITE
        push    1
        call    DrawChar
        push    80
        push    8
        push    word [coins]
        push    2
        push    C_WHITE
        push    1
        call    DrawNumber
        push    128
        push    0
        push    str_world
        push    C_WHITE
        push    1
        call    DrawString
        push    128
        push    8
        push    str_w11
        push    C_WHITE
        push    1
        call    DrawString
        push    184
        push    0
        push    str_time
        push    C_WHITE
        push    1
        call    DrawString
        mov     ax, C_WHITE             ; "hurry": blink red below 100
        cmp     word [time_left], 100
        jae     .tc
        test    byte [frame_count], 8
        jz      .tc
        mov     ax, C_RED
.tc:    push    184
        push    8
        push    word [time_left]
        push    3
        push    ax
        push    1
        call    DrawNumber
        push    224
        push    0
        push    str_lives
        push    C_WHITE
        push    1
        call    DrawString
        push    224
        push    8
        push    'x'
        push    C_WHITE
        push    1
        call    DrawChar
        push    232
        push    8
        push    word [lives]
        push    2
        push    C_WHITE
        push    1
        call    DrawNumber
        push    268
        push    0
        push    str_health
        push    C_WHITE
        push    1
        call    DrawString
        push    272                     ; two hearts: HP 1 = one filled, HP 2 = two
        push    8
        push    gfx_heart_full
        push    0
        call    DrawSprite
        mov     si, gfx_heart_full
        cmp     byte [hero_hp], 2
        jae     .h2
        mov     si, gfx_heart_empty
.h2:    push    284
        push    8
        push    si
        push    0
        call    DrawSprite
        popa
        ret

; -----------------------------------------------------------------------------
; RenderGame
;   Purpose : Frame step 9: draw the whole world into the frame buffer
;   Inputs  : none
;   Outputs : frame buffer
;   Changes : none
; -----------------------------------------------------------------------------
RenderGame:
        call    ClearFB
        call    DrawDecor
        call    DrawMap
        call    DrawFxAndFlag
        call    DrawEntities
        call    DrawHero
        call    DrawHUD
        ret

; ==============================================================================
;  STATE HANDLERS  (Module 14).  Each one runs once per timer tick.
; ==============================================================================
; ---- PLAYING : the frame order of Section 5.13 --------------------------------

; -----------------------------------------------------------------------------
; St_Playing
;   Purpose : PLAYING state: one frame in the order of Section 5.13
;   Inputs  : none
;   Outputs : game state, screen
;   Changes : none
; -----------------------------------------------------------------------------
St_Playing:
        pusha
        mov     byte [state_first], 0
        push    SC_P
        call    KeyEdge
        test    al, al
        jz      .noP
        push    ST_PAUSED
        call    ChangeState
        jmp     .out
.noP:   push    SC_ESC
        call    KeyEdge
        test    al, al
        jz      .run
        push    ST_TITLE
        call    ChangeState
        jmp     .out
.run:   inc     word [frame_count]
%ifdef DEBUG
        call    DebugKeys
%endif
        call    UpdateHero              ; 3
        call    UpdateEnemies           ; 4
        call    ResolveHeroEntities     ; 5
        call    CollectCoins
        call    UpdateClock             ; 6
        call    CheckHeroEnd            ; 7
        call    UpdateFx
        call    UpdateCamera            ; 8
        call    UpdateSound
        call    RenderGame              ; 9
        call    FlipBuffer              ; 10
.out:   popa
        ret

; ---- PAUSED -------------------------------------------------------------------

; -----------------------------------------------------------------------------
; St_Paused
;   Purpose : PAUSED state: overlay once, wait for P (resume) or Esc (title)
;   Inputs  : none
;   Outputs : screen / state
;   Changes : none
; -----------------------------------------------------------------------------
St_Paused:
        pusha
        cmp     byte [state_first], 0
        je      .keys
        mov     byte [state_first], 0
        push    64
        push    72
        push    192
        push    48
        push    C_DARK
        call    FillRect
        call    Frame
        push    84
        push    str_paused
        push    C_YELLOW
        push    2
        call    DrawCentered
        push    106
        push    str_pkey
        push    C_WHITE
        push    1
        call    DrawCentered
        call    FlipBuffer
.keys:  push    SC_P
        call    KeyEdge
        test    al, al
        jz      .e
        push    ST_PLAYING
        call    ChangeState
        jmp     short .x
.e:     push    SC_ESC
        call    KeyEdge
        test    al, al
        jz      .x
        push    ST_TITLE
        call    ChangeState
.x:     popa
        ret

; -----------------------------------------------------------------------------
; Frame
;   Purpose : White border of the pause box
;   Inputs  : none
;   Outputs : drawn
;   Changes : none
; -----------------------------------------------------------------------------
Frame:
        pusha
        push    64
        push    72
        push    192
        push    2
        push    C_WHITE
        call    FillRect
        push    64
        push    118
        push    192
        push    2
        push    C_WHITE
        call    FillRect
        push    64
        push    72
        push    2
        push    48
        push    C_WHITE
        call    FillRect
        push    254
        push    72
        push    2
        push    48
        push    C_WHITE
        call    FillRect
        popa
        ret

; ---- DYING --------------------------------------------------------------------

; -----------------------------------------------------------------------------
; St_Dying
;   Purpose : DYING state: Mario falls without collisions, then life lost or game over
;   Inputs  : none
;   Outputs : hero, lives, state
;   Changes : none
; -----------------------------------------------------------------------------
St_Dying:
        pusha
        mov     byte [state_first], 0
        mov     ax, [hero_vy]           ; no collisions: simple gravity fall
        add     ax, GRAVITY
        cmp     ax, FALL_MAX
        jle     .g
        mov     ax, FALL_MAX
.g:     mov     [hero_vy], ax
        mov     al, [hero_vy]
        add     [hero_yf], al
        mov     al, [hero_vy+1]
        cbw
        adc     [hero_y], ax
        mov     byte [hero_ground], 0
        inc     word [frame_count]
        call    UpdateSound
        call    RenderGame
        call    FlipBuffer
        dec     word [die_timer]
        jnz     .x
        dec     word [lives]
        jz      .over
        push    ST_LIFELOST
        call    ChangeState
        jmp     short .x
.over:  push    ST_GAMEOVER
        call    ChangeState
.x:     popa
        ret

; ---- LIFE LOST ----------------------------------------------------------------

; -----------------------------------------------------------------------------
; St_LifeLost
;   Purpose : LIFE LOST screen for about 2 seconds, then ResetLevel and PLAYING
;   Inputs  : none
;   Outputs : screen / state
;   Changes : none
; -----------------------------------------------------------------------------
St_LifeLost:
        pusha
        cmp     byte [state_first], 0
        je      .t
        mov     byte [state_first], 0
        mov     word [ll_timer], 60     ; about 2 seconds
        call    ClearBlack
        push    56
        push    str_world1
        push    C_WHITE
        push    2
        call    DrawCentered
        push    128
        push    90
        push    gfx_small_stand
        push    0
        call    DrawSprite
        push    152
        push    94
        push    'x'
        push    C_WHITE
        push    2
        call    DrawChar
        push    172
        push    94
        push    word [lives]
        push    2
        push    C_WHITE
        push    2
        call    DrawNumber
        push    130
        push    str_ready
        push    C_YELLOW
        push    1
        call    DrawCentered
        call    FlipBuffer
.t:     dec     word [ll_timer]
        jnz     .x
        call    ResetLevel
        push    ST_PLAYING
        call    ChangeState
.x:     popa
        ret

; -----------------------------------------------------------------------------
; ClearBlack
;   Purpose : Fill the whole frame buffer with black
;   Inputs  : none
;   Outputs : frame buffer
;   Changes : none
; -----------------------------------------------------------------------------
ClearBlack:
        pusha
        push    es
        mov     es, [fb_seg]
        xor     di, di
        xor     ax, ax
        mov     cx, SCREEN_W*SCREEN_H/2
        rep     stosw
        pop     es
        popa
        ret

; ---- GAME OVER ----------------------------------------------------------------

; -----------------------------------------------------------------------------
; St_GameOver
;   Purpose : GAME OVER screen; Enter returns to the title
;   Inputs  : none
;   Outputs : screen / state
;   Changes : none
; -----------------------------------------------------------------------------
St_GameOver:
        pusha
        cmp     byte [state_first], 0
        je      .k
        mov     byte [state_first], 0
        call    ClearBlack
        push    50
        push    str_gameover
        push    C_RED
        push    4
        call    DrawCentered
        push    100
        push    str_final
        push    C_WHITE
        push    2
        call    DrawCentered
        push    124
        push    120
        push    word [score_lo]
        push    word [score_hi]
        push    6
        push    C_YELLOW
        call    DrawNumber32
        push    160
        push    str_enter
        push    C_LGRAY
        push    1
        call    DrawCentered
        call    FlipBuffer
.k:     push    SC_ENTER
        call    KeyEdge
        test    al, al
        jz      .x
        push    ST_TITLE
        call    ChangeState
.x:     popa
        ret

; ---- WIN SEQUENCE (Section 5.11) ----------------------------------------------

; -----------------------------------------------------------------------------
; St_Win
;   Purpose : WIN state: slide down the pole, walk to the castle, then LEVEL COMPLETE
;   Inputs  : none
;   Outputs : hero, flag, state
;   Changes : none
; -----------------------------------------------------------------------------
St_Win:
        pusha
        mov     byte [state_first], 0
        inc     word [frame_count]
        mov     al, [win_phase]
        test    al, al
        jnz     .p1
        ; phase 0: Mario and the flag slide down the pole
        mov     ax, [hero_y]
        add     ax, 3
        call    HeroHeight
        mov     bx, POLE_BASE_Y
        sub     bx, ax                  ; lowest top y
        mov     ax, [hero_y]
        add     ax, 3
        cmp     ax, bx
        jle     .sl
        mov     ax, bx
.sl:    mov     [hero_y], ax
        mov     byte [hero_ground], 0
        cmp     word [flag_y], 128
        jge     .fd
        add     word [flag_y], 3
.fd:    cmp     ax, bx
        jl      .draw
        cmp     word [flag_y], 128
        jl      .draw
        mov     byte [win_phase], 1
        mov     word [win_timer], 0
        mov     byte [hero_ground], 1
        mov     word [hero_x], POLE_X+6
        jmp     short .draw
.p1:    cmp     al, 1
        jne     .p2
        ; phase 1: walk to the castle door
        mov     byte [hero_ground], 1
        mov     word [hero_vx], 0100h
        add     word [hero_x], 2
        inc     word [win_timer]
        cmp     word [win_timer], 14
        jb      .draw
        mov     byte [hero_hidden], 1   ; enters the castle
        mov     byte [win_phase], 2
        mov     word [win_timer], 0
        jmp     short .draw
.p2:    inc     word [win_timer]
        cmp     word [win_timer], 20
        jb      .draw
        push    ST_COMPLETE
        call    ChangeState
.draw:  call    RenderGame
        call    FlipBuffer
        popa
        ret

; ---- LEVEL COMPLETE -----------------------------------------------------------

; -----------------------------------------------------------------------------
; St_Complete
;   Purpose : LEVEL COMPLETE: time bonus (time x 50), results, Enter returns to the title
;   Inputs  : none
;   Outputs : score, screen / state
;   Changes : none
; -----------------------------------------------------------------------------
St_Complete:
        pusha
        cmp     byte [state_first], 0
        je      .k
        mov     byte [state_first], 0
        mov     ax, [time_left]         ; time left x 50 becomes bonus points
        mov     [bonus_secs], ax
        mov     bx, 50
        mul     bx
        mov     [bonus_pts], ax
        push    ax
        call    AddScore
        call    ClearBlack
        push    28
        push    str_clear
        push    C_YELLOW
        push    2
        call    DrawCentered
        push    64
        push    88
        push    str_score
        push    C_WHITE
        push    2
        call    DrawString
        push    184
        push    92
        push    word [score_lo]
        push    word [score_hi]
        push    6
        push    C_YELLOW
        call    DrawNumber32
        push    64
        push    108
        push    str_coins
        push    C_WHITE
        push    2
        call    DrawString
        push    184
        push    112
        push    word [coins]
        push    2
        push    C_YELLOW
        push    1
        call    DrawNumber
        push    64
        push    136
        push    str_tleft
        push    C_WHITE
        push    1
        call    DrawString
        push    152
        push    136
        push    word [bonus_secs]
        push    3
        push    C_YELLOW
        push    1
        call    DrawNumber
        push    184
        push    136
        push    str_x50
        push    C_WHITE
        push    1
        call    DrawString
        push    216
        push    136
        push    word [bonus_pts]
        push    5
        push    C_YELLOW
        push    1
        call    DrawNumber
        push    170
        push    str_enter
        push    C_LGRAY
        push    1
        call    DrawCentered
        call    FlipBuffer
.k:     push    SC_ENTER
        call    KeyEdge
        test    al, al
        jz      .x
        push    ST_TITLE
        call    ChangeState
.x:     popa
        ret

; ---- TITLE --------------------------------------------------------------------

; -----------------------------------------------------------------------------
; St_Title
;   Purpose : TITLE state: menu with Up/Down/Enter, F1 test screen, Esc quits
;   Inputs  : none
;   Outputs : menu, state
;   Changes : none
; -----------------------------------------------------------------------------
St_Title:
        pusha
        cmp     byte [state_first], 0
        je      .in
        mov     byte [state_first], 0
        mov     byte [menu_dirty], 1
.in:    push    SC_UP
        call    KeyEdge
        test    al, al
        jz      .dn
        mov     byte [menu_sel], 0
        mov     byte [menu_dirty], 1
.dn:    push    SC_DOWN
        call    KeyEdge
        test    al, al
        jz      .en
        mov     byte [menu_sel], 1
        mov     byte [menu_dirty], 1
.en:    push    SC_F1
        call    KeyEdge
        test    al, al
        jz      .e2
        push    ST_TEST
        call    ChangeState
        jmp     .x
.e2:    push    SC_ESC
        call    KeyEdge
        test    al, al
        jz      .e3
        push    ST_EXIT
        call    ChangeState
        jmp     .x
.e3:    push    SC_ENTER
        call    KeyEdge
        test    al, al
        jz      .rd
        cmp     byte [menu_sel], 0
        jne     .quit
        call    NewGame
        push    ST_PLAYING
        call    ChangeState
        jmp     .x
.quit:  push    ST_EXIT
        call    ChangeState
        jmp     .x
.rd:    cmp     byte [menu_dirty], 0
        je      .x
        mov     byte [menu_dirty], 0
        call    RenderTitle
        call    FlipBuffer
.x:     popa
        ret

; -----------------------------------------------------------------------------
; RenderTitle
;   Purpose : Draw the title screen: brick border, ground, Mario, Goomba, title, menu, team line
;   Inputs  : none
;   Outputs : frame buffer
;   Changes : none
; -----------------------------------------------------------------------------
RenderTitle:
        pusha
        call    ClearFB
        xor     bx, bx                  ; brick border
.top:   push    bx
        push    0
        push    T_BRICK
        call    DrawTile
        push    bx
        push    176
        push    T_BRICK
        call    DrawTile
        add     bx, TILE
        cmp     bx, SCREEN_W
        jb      .top
        mov     bx, TILE
.side:  push    0
        push    bx
        push    T_BRICK
        call    DrawTile
        push    304
        push    bx
        push    T_BRICK
        call    DrawTile
        add     bx, TILE
        cmp     bx, 176
        jb      .side
        mov     bx, TILE                ; ground strip
.gr:    push    bx
        push    160
        push    T_GROUND
        call    DrawTile
        push    bx
        push    160+TILE
        push    T_DIRT
        call    DrawTile
        add     bx, TILE
        cmp     bx, 304
        jb      .gr
        push    32
        push    144
        push    gfx_small_stand
        push    0
        call    DrawSprite
        push    260
        push    144
        push    gfx_goomba
        push    0
        call    DrawSprite
        push    29                      ; title: dark shadow then red letters
        push    43
        push    str_title
        push    C_DARK
        push    3
        call    DrawString
        push    28
        push    42
        push    str_title
        push    C_RED
        push    3
        call    DrawString
        push    78
        push    str_engine
        push    C_WHITE
        push    1
        call    DrawCentered
        push    64                      ; menu box
        push    98
        push    192
        push    52
        push    C_DARK
        call    FillRect
        mov     ax, C_WHITE
        mov     bx, C_WHITE
        cmp     byte [menu_sel], 0
        jne     .c
        mov     ax, C_YELLOW
        jmp     short .c2
.c:     mov     bx, C_YELLOW
.c2:    push    92
        push    106
        push    str_start
        push    ax
        push    2
        call    DrawString
        push    92
        push    128
        push    str_exit
        push    bx
        push    2
        call    DrawString
        mov     ax, 106                 ; selection arrow
        cmp     byte [menu_sel], 0
        je      .a
        mov     ax, 128
.a:     push    72
        push    ax
        push    '>'
        push    C_YELLOW
        push    2
        call    DrawChar
        push    164
        push    str_team
        push    C_WHITE
        push    1
        call    DrawCentered
        popa
        ret

; ---- TEST SCREEN (F1 on the title screen): colours, rectangles, sprites ------

; -----------------------------------------------------------------------------
; St_Test
;   Purpose : TEST state: colours, rectangles and sprite drawing (F1 on the title screen)
;   Inputs  : none
;   Outputs : screen / state
;   Changes : none
; -----------------------------------------------------------------------------
St_Test:
        pusha
        cmp     byte [state_first], 0
        je      .k
        mov     byte [state_first], 0
        call    RenderTest
        call    FlipBuffer
.k:     call    AnyKeyEdge
        test    al, al
        jz      .x
        push    ST_TITLE
        call    ChangeState
.x:     popa
        ret

; -----------------------------------------------------------------------------
; RenderTest
;   Purpose : Draw the 32 palette colours and sprites normal / mirrored / half transparent / clipped
;   Inputs  : none
;   Outputs : frame buffer
;   Changes : none
; -----------------------------------------------------------------------------
RenderTest:
        pusha
        call    ClearBlack
        xor     bx, bx                  ; 32 colour swatches (FillRect)
.sw:    mov     ax, bx
        and     ax, 15
        shl     ax, 4
        add     ax, 32
        mov     cx, bx
        shr     cx, 4
        shl     cx, 4
        add     cx, 8
        push    ax
        push    cx
        push    14
        push    14
        push    bx
        call    FillRect
        inc     bx
        cmp     bx, PAL_COUNT
        jb      .sw
        push    8
        push    44
        push    str_test
        push    C_WHITE
        push    1
        call    DrawString
        mov     si, test_list           ; sprites: normal, mirrored, half-transparent
        mov     bx, 60
.sp:    mov     dx, [si]
        test    dx, dx
        jz      .edges
        push    bx
        push    60
        push    dx
        push    0
        call    DrawSprite
        push    bx
        push    100
        push    dx
        push    1
        call    DrawSprite
        push    bx
        push    140
        push    dx
        push    2
        call    DrawSprite
        add     bx, 20
        add     si, 2
        jmp     short .sp
.edges: push    -8                      ; clipping at all four edges
        push    170
        push    gfx_small_stand
        push    0
        call    DrawSprite
        push    312
        push    170
        push    gfx_small_stand
        push    1
        call    DrawSprite
        push    150
        push    -8
        push    gfx_goomba
        push    0
        call    DrawSprite
        push    190
        push    192
        push    gfx_koopa1
        push    0
        call    DrawSprite
        push    8
        push    184
        push    str_anykey
        push    C_YELLOW
        push    1
        call    DrawString
        popa
        ret

%ifdef DEBUG

; -----------------------------------------------------------------------------
; DebugKeys
;   Purpose : Developer teleports for testing (only in the DEBUG build, never in MARIO.COM)
;   Inputs  : none
;   Outputs : hero position / forms
;   Changes : none
; -----------------------------------------------------------------------------
DebugKeys:
        pusha
        push    3Ch
        call    KeyEdge
        test    al, al
        jz      .f3
        add     word [hero_x], 250
.f3:    push    3Dh
        call    KeyEdge
        test    al, al
        jz      .f4
        call    GrowHero
.f4:    push    3Eh
        call    KeyEdge
        test    al, al
        jz      .f5
        mov     word [hero_x], 840
        mov     word [hero_y], 100
        mov     word [camera_x], 640
.f5:    push    3Fh
        call    KeyEdge
        test    al, al
        jz      .f6
        mov     word [time_left], 5
.f6:    push    40h                     ; F6: under the first mushroom block
        call    KeyEdge
        test    al, al
        jz      .f7
        mov     word [hero_x], 160
        mov     word [hero_y], 144
.f7:    push    41h                     ; F7: high above the first Goomba
        call    KeyEdge
        test    al, al
        jz      .f8
        mov     ax, [enemies+E_X]
        mov     [hero_x], ax
        mov     word [hero_y], 70
        mov     word [hero_vy], 0
.f8:    push    42h                     ; F8: high above the first Koopa
        call    KeyEdge
        test    al, al
        jz      .x
        mov     word [hero_x], 50*16-12
        mov     word [hero_y], 70
        mov     word [hero_vy], 0
        jmp     .x
.x:     push    43h                     ; F9: Koopa #2 becomes a sliding shell
        call    KeyEdge
        test    al, al
        jz      .y
        mov     si, enemies+5*E_SIZE
        mov     byte [si+E_STATE], ES_SLIDE
        mov     word [si+E_SPEED], SPEED_SHELL
        mov     byte [si+E_DIR], -1
        mov     byte [si+E_TIMER], 0
.y:     push    44h                     ; F10: under the first "?" coin block
        call    KeyEdge
        test    al, al
        jz      .z
        mov     word [hero_x], 250
        mov     word [hero_y], 144
.z:     push    57h                     ; F11: under the first brick (use after F3)
        call    KeyEdge
        test    al, al
        jz      .w
        mov     word [hero_x], 238
        mov     word [hero_y], 128
.w:     push    58h                     ; F12: straight to the flag pole (high up)
        call    KeyEdge
        test    al, al
        jz      .v
        mov     word [hero_x], 908
        mov     word [hero_y], 50
        mov     word [camera_x], 640
.v:     popa
        ret
%endif


; ==============================================================================
;  DATA
; ==============================================================================
state_table     dw St_Title, St_Playing, St_Paused, St_Dying, St_LifeLost
                dw St_Win, St_Complete, St_GameOver, St_Exit, St_Test

; ---- tile tables, indexed by tile code ----------------------------------------
tile_chars      db ".GDBQMES[]()oPFXcrd"        ; character in the text map = tile code
TC_LEN          equ $-tile_chars
tile_solid      db 0,1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,0,0,0
tile_opaque     db 0,1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,1,0,1
tile_gfx        dw 0, gfx_t_ground, gfx_t_dirt, gfx_t_brick, gfx_t_qblock, gfx_t_qblock
                dw gfx_t_empty, gfx_t_stair, gfx_t_pipe_tl, gfx_t_pipe_tr
                dw gfx_t_pipe_bl, gfx_t_pipe_br, gfx_coin, gfx_t_pole, gfx_t_poletop
                dw gfx_t_stair, gfx_t_brick, gfx_t_cbat, gfx_t_cdoor

; ---- the level, 60 columns x 12 rows ------------------------------------------
;  . sky  G grass ground  D dirt  B brick  Q "?" coin  M "?" mushroom  S stair
;  [ ] pipe top  ( ) pipe body  o coin  F P pole top/body  X pole base
;  r c d castle battlement / wall / door
map_text:
        db      "............................................................"      ; row  0
        db      "............................................................"      ; row  1
        db      ".........................................................F.."      ; row  2
        db      "..........................................ooo............P.."      ; row  3
        db      ".........................................................P.."      ; row  4
        db      ".........................................................P.."      ; row  5
        db      "..........M....BQBQB..............Q......BBMBB........S..P.."      ; row  6
        db      ".......................oooo...........[].......ooo...SS..Prr"      ; row  7
        db      ".............o................[].o....()............SSS..Pcc"      ; row  8
        db      ".....o........................()......()...........SSSS..Xcd"      ; row  9
        db      "GGGGGGGGGGGGGGGGGGGGGGGG...GGGGGGGGGGGGGGGGGGGG..GGGGGGGGGGG"      ; row 10
        db      "DDDDDDDDDDDDDDDDDDDDDDDD...DDDDDDDDDDDDDDDDDDDD..DDDDDDDDDDD"      ; row 11

; ---- hero sprite tables: stand, run1, run2, jump ------------------------------
small_tab       dw gfx_small_stand, gfx_small_run1, gfx_small_run2, gfx_small_jump
super_tab       dw gfx_super_stand, gfx_super_run1, gfx_super_run2, gfx_super_jump

; ---- stomp chain points (Section 5.4); the 11th stomp is a 1-UP ----------------
chain_pts       dw 100, 200, 400, 500, 800, 1000, 2000, 4000, 5000, 8000

; ---- enemy start table: copied to the working table by ResetLevel -------------
%macro ENEMY 4                          ; type, x, y, speed   (starts facing left)
        db      %1, ES_IDLE
        dw      %2, %3, %4
        db      0FFh, 0, 0, 0
        dw      0
        db      0, 0
%endmacro
enemy_init:
        ENEMY   ET_GOOMBA, 14*16, 144, SPEED_GOOMBA
        ENEMY   ET_GOOMBA, 21*16, 144, SPEED_GOOMBA
        ENEMY   ET_GOOMBA, 33*16, 144, SPEED_GOOMBA
        ENEMY   ET_KOOPA,  35*16, 144, SPEED_KOOPA
        ENEMY   ET_GOOMBA, 43*16, 144, SPEED_GOOMBA
        ENEMY   ET_KOOPA,  50*16, 144, SPEED_KOOPA
        times   4*E_SIZE db 0           ; free records (mushrooms are spawned here)

; ---- background decoration: x, y, bitmap (clouds y<100 scroll at half speed) --
decor           dw 40, 30, gfx_cloud, 230, 52, gfx_cloud, 390, 26, gfx_cloud
                dw 560, 48, gfx_cloud, 40, 144, gfx_bush, 330, 144, gfx_bush
                dw 690, 144, gfx_bush, 0FFFFh

test_list       dw gfx_small_stand, gfx_small_run1, gfx_small_jump, gfx_super_stand
                dw gfx_goomba, gfx_koopa1, gfx_shell, gfx_mush, gfx_coin, 0

; ---- text ----------------------------------------------------------------------
str_score       db "SCORE", 0
str_coins       db "COINS", 0
str_world       db "WORLD", 0
str_w11         db "1-1", 0
str_time        db "TIME", 0
str_lives       db "LIVES", 0
str_health      db "HEALTH", 0
str_title       db "SUPER MARIO", 0
str_engine      db "E N G I N E", 0
str_start       db "START GAME", 0
str_exit        db "EXIT", 0
str_team        db "BCS FALL 26 - AHMAD AFAN", 0
str_paused      db "PAUSED", 0
str_pkey        db "P=RESUME ESC=TITLE", 0
str_world1      db "WORLD 1-1", 0
str_ready       db "GET READY!", 0
str_gameover    db "GAME OVER", 0
str_final       db "FINAL SCORE", 0
str_enter       db "PRESS ENTER", 0
str_clear       db "COURSE CLEAR!", 0
str_tleft       db "TIME LEFT", 0
str_x50         db "x50=", 0
str_test        db "GRAPHICS TEST SCREEN", 0
str_anykey      db "PRESS ANY KEY", 0
msg_nomem       db "Not enough memory for the frame buffer.", 13, 10, "$"

; ---- variables, grouped by purpose ---------------------------------------------
; system / interrupts
old08           dd 0
old09           dd 0
ticks           dw 0
last_tick       dw 0
elapsed         dw 1
chain_acc       dw 0
kb_e0           db 0
snd_timer       db 0
fb_seg          dw 0
draw_seg        dw 0
font_off        dw 0
font_seg        dw 0
; state machine
state           db 0
state_first     db 0
menu_sel        db 0
menu_dirty      db 0
frame_count     dw 0
die_timer       dw 0
ll_timer        dw 0
win_phase       db 0
win_timer       dw 0
flag_y          dw 36
bonus_secs      dw 0
bonus_pts       dw 0
; hero
hero_x          dw HERO_START_X
hero_xf         db 0
hero_y          dw GROUND_Y-16
hero_yf         db 0
hero_vx         dw 0
hero_vy         dw 0
hero_face       db 0
hero_ground     db 1
hero_form       db 0
hero_hp         db 1
hero_invuln     db 0
hero_chain      db 0
hero_latch      db 0
hero_hidden     db 0
hero_prevfeet   dw 0
; score / clock / camera
score_lo        dw 0
score_hi        dw 0
coins           dw 0
lives           dw START_LIVES
time_left       dw START_TIME
clock_sub       dw 0
camera_x        dw 0
; effects
fx_t            times 4 db 0
fx_x            times 4 dw 0
fx_y            times 4 dw 0
; keyboard tables
keytab          times 128 db 0
keyedge         times 128 db 0
; maps and enemies
map_orig        times MAP_W*MAP_H db 0
map_work        times MAP_W*MAP_H db 0
enemies         times E_COUNT*E_SIZE db 0

%include "sprites.inc"

