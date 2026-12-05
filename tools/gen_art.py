#!/usr/bin/env python3
"""
gen_art.py - original artwork for SUPER MARIO ENGINE (COAL semester project)

All sprites / tiles are drawn here as small ASCII pictures (one character =
one pixel) and are converted to NASM 'db' lines in ../src/sprites.inc.
Colour letters map to our own VGA palette (also emitted by this script).
Index 0 is transparent in sprites.
Run:  python3 gen_art.py      -> writes ../src/sprites.inc and art_preview.png
"""
import math, sys
from PIL import Image

# ---- palette: letter -> (index, (r,g,b) 8-bit) ---------------------------
PAL = {
 '.': (0,  (0,0,0)),          # transparent / black
 '1': (3,  (200,200,200)),
 'W': (2,  (252,252,252)),
 'R': (4,  (216,40,0)),
 'S': (5,  (252,188,120)),
 'N': (6,  (120,56,0)),
 'U': (7,  (0,88,200)),
 'b': (8,  (200,76,12)),
 'm': (9,  (104,36,0)),
 'd': (10, (200,128,56)),
 'g': (11, (0,168,0)),
 'G': (12, (0,104,0)),
 'q': (13, (252,160,68)),
 'o': (14, (88,32,0)),
 'Y': (15, (252,216,40)),
 'K': (16, (20,20,20)),
 'x': (17, (176,84,20)),
 'f': (18, (252,220,170)),
 't': (19, (232,184,120)),
 'T': (20, (160,112,60)),
 'p': (21, (120,224,40)),
 'P': (22, (0,168,0)),
 'Q': (23, (0,96,0)),
 'h': (24, (240,40,60)),
 'e': (25, (60,60,70)),
 'c': (26, (200,220,252)),
 'l': (27, (40,200,60)),
 'Z': (29, (200,140,0)),
}
SKY = (1, (92,148,252))
EXTRA = {                     # palette entries used directly by code
 1: (92,148,252),   # sky
 28:(252,224,60),   # HUD / title yellow
 30:(150,150,160),  # grey
 31:(252,120,40),   # orange accent
}

def pal_dump():
    cols = {}
    for k,(i,rgb) in PAL.items(): cols[i]=rgb
    for i,rgb in EXTRA.items(): cols[i]=rgb
    cols[0]=(0,0,0)
    n = 32
    out=[]
    for i in range(n):
        r,g,b = cols.get(i,(0,0,0))
        out.append((r>>2,g>>2,b>>2))
    return out

def blank(w,h): return [['.']*w for _ in range(h)]
def fix(rows,w,h,name):
    rows=[r.ljust(w,'.') for r in rows]
    rows += ['.'*w]*(h-len(rows))
    assert len(rows)==h,(name,len(rows),h)
    for i,r in enumerate(rows):
        assert len(r)==w,(name,i,len(r),w)
    return rows

SPR = {}   # name -> rows
def add(name,rows,w=16,h=16): SPR[name]=fix(rows,w,h,name)

# ---------------- Small hero (facing right) ------------------------------
HEAD = [
"....RRRRRR......",
"...RRRRRRRRR....",
"...NNNSSNS......",
"..NSNSSSNSSS....",
"..NSNNSSSNSSS...",
"..NNSSSSNNNN....",
"....SSSSSSS.....",
]
small_body = {
'stand':[
"...RRUURRR......",
"..RRRUURRURRR...",
".RRRRUUUUURRRR..",
".SSRUYUUUYURSS..",
".SSSUUUUUUUSSS..",
"..SUUUUUUUUUS...",
"...UUUU..UUUU...",
"..NNNN....NNNN..",
".NNNNN....NNNNN.",
],
'run1':[
"...RRUURRR......",
"..RRRUUURRRR....",
".SSRRUUUUUSS....",
".SSSUUYUUYUSS...",
"..SUUUUUUUUU....",
"...UUUUUUUU.....",
"..UUUUU..UUU....",
".NNNNN....NNN...",
".NNNN......NNNN.",
],
'run2':[
"...RRUURRR......",
"..RRRUUURRRR....",
"..RRRUUUUURR....",
"..SUUYUUUYUUS...",
"..SSUUUUUUUSS...",
"....UUUUUUU.....",
"....UUU.UUUUU...",
"...NNN....NNNNN.",
"..NNNN....NNNN..",
],
'jump':[
"..SRRUURRRSS....",
".SSRRUURRRRSS...",
"..RRRUUUURRR....",
"..RUYUUUUYUR....",
"...UUUUUUUUU....",
"..UUUUUUUUUUU...",
".UUUU.....UUUU..",
"NNNN.......NNNN.",
"NNN.........NNN.",
],
}
for k,body in small_body.items():
    add('small_'+k, HEAD+body)

# ---------------- Super hero 16x32 ---------------------------------------
sup_top = HEAD + [
"...RRUURRR......",
"..RRRUURRURRR...",
".RRRRUUUUURRRR..",
".SSRRUUUUURRSS..",
".SSSUUUUUUUSSS..",
"..SSUYUUUYUSS...",
"...UUUUUUUUU....",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
"..UUUUUUUUUUU...",
]
assert len(sup_top)==25, len(sup_top)
sup_legs = {
'stand':[
"..UUUUU.UUUUU...",
"..UUUU...UUUU...",
"..UUUU...UUUU...",
"..UUUU...UUUU...",
".NNNNN...NNNNN..",
".NNNNN...NNNNN..",
".NNNNN...NNNNN..",
],
'run1':[
"..UUUUU..UUUU...",
"..UUUU....UUU...",
"..UUUU.....UUU..",
"..UUUU.....UUU..",
".NNNNN.....NNN..",
".NNNNN....NNNN..",
"..NNNN....NNNNN.",
],
'run2':[
"...UUUUUUUUU....",
"....UUUUUUU.....",
"....UUU.UUU.....",
"....UUU.UUUU....",
"...NNNN.NNNNN...",
"...NNNN..NNNN...",
"..NNNN....NNNN..",
],
'jump':[
".UUUUU..UUUUU...",
".UUUU....UUUUU..",
"UUUU......UUUU..",
"UUU.......UUUU..",
"NNNN.......NNNN.",
"NNNN.......NNNN.",
"NNN.........NNN.",
],
}
for k,legs in sup_legs.items():
    rows = sup_top + legs
    add('super_'+k, rows, 16, 32)
# raised arms for super jump: tweak rows 7-9
r = SPR['super_jump']
r[7]  = "..SRRUURRRSS....".ljust(16,'.')
r[8]  = ".SSRRUURRRRSS...".ljust(16,'.')
r[9]  = "..RRRUUUURRR....".ljust(16,'.')
r[10] = "..RRRUUUURRR....".ljust(16,'.')
r[11] = "...UUUUUUUUU....".ljust(16,'.')

# ---------------- Enemies -------------------------------------------------
add('goomba',[
"......xxxx......",
"....xxxxxxxx....",
"...xxxxxxxxxx...",
"..xxxWWxxWWxxx..",
".xxxxWKxxKWxxxx.",
".xxKKxKxxKxKKxx.",
".xxxxxxxxxxxxxx.",
"..xxxxxxxxxxxx..",
"...xxffffffxx...",
"....ffffffff....",
"...ffffffffff...",
"...ffffffffff...",
"..KKKff..ffKKK..",
".KKKKK....KKKKK.",
".KKKKK....KKKKK.",
])
add('goomba_flat',[""]*10+[
"....xxxxxxxx....",
"..xxxWKxxKWxxx..",
".xxxxxxxxxxxxxx.",
".xxffffffffffxx.",
"..KKKKffffKKKK..",
"..KKKK....KKKK..",
])
# (koopa drawn below with explicit rows)
KOOPA_A = [
"........YYY.....",
".......YYYYY....",
".......YWKYYY...",
".......YYYYYY...",
"......YYYYY.....",
"....GGGGGGG.....",
"...GggGggGgG....",
"..GgggGggGggG...",
"..GgggGggGggG...",
"..GGGGGGGGGGG...",
"...YYYYYYYYY....",
"...YYYYYYYYY....",
"...YYY...YYY....",
"..YYYY...YYYY...",
"................",
"................",
]
KOOPA_B = KOOPA_A[:12] + [
"....YYY.YYY.....",
"...YYYY.YYYY....",
"................",
"................",
]
add('koopa1',KOOPA_A)
add('koopa2',KOOPA_B)
add('shell',[""]*4+[
".....GGGGGG.....",
"...GGggggggGG...",
"..GggGggggGggG..",
".GgggGggggGgggG.",
".GggggGGGGggggG.",
".GGGGGGGGGGGGGG.",
".WWWWWWWWWWWWWW.",
"..WWWWWWWWWWWW..",
"....WWWWWWWW....",
])
add('mush',[
"......RRRR......",
"....RRWWRRRR....",
"...RWWWWRRWWR...",
"..RRWWWWRRWWRR..",
"..RRRWWRRRRRRR..",
".RRRRRRRRRRRRRR.",
".RRWWRRRRRWWWRR.",
".RWWWWRRRRWWWWR.",
".RWWWWRRRRWWWWR.",
".RRWWRRRRRWWRR..",
"..ffffffffffff..",
"...ffKffffKff...",
"...ffKffffKff...",
"...ffffffffff...",
"....ffffffff....",
"................",
])
add('coin',[
"................",
"......ZZZZ......",
".....ZYYYYZ.....",
"....ZYYYWYYZ....",
"....ZYYWYYYZ....",
"....ZYYWYYYZ....",
"....ZYYWYYYZ....",
"....ZYYWYYYZ....",
"....ZYYWYYYZ....",
"....ZYYWYYYZ....",
"....ZYYYYYYZ....",
"....ZYYYYYYZ....",
".....ZYYYYZ.....",
"......ZZZZ......",
"................",
"................",
])
add('flag',[
"................",
"..............WW",
"..........WWWWWW",
"......WWWWWWWWWW",
"..WWWWWRRWWWWWWW",
"WWWWWWRRRRWWWWWW",
"..WWWWWRRWWWWWWW",
"......WWWWWWWWWW",
"..........WWWWWW",
"..............WW",
"................",
"................",
"................",
"................",
"................",
"................",
])
add('heart_full',[
".hh..hh.",
"hWhhhhhh",
"hhhhhhhh",
"hhhhhhhh",
".hhhhhh.",
"..hhhh..",
"...hh...",
"........",
],8,8)
add('heart_empty',[
".ee..ee.",
"eeeeeeee",
"eeeeeeee",
"eeeeeeee",
".eeeeee.",
"..eeee..",
"...ee...",
"........",
],8,8)

# ---------------- Tiles ---------------------------------------------------
def tile_ground():
    rows=[]
    for r in range(16):
        if r<3: rows.append(''.join('l' if (r==0 and c%5==2) else 'g' for c in range(16)))
        elif r==3: rows.append('G'*16)
        else:
            s=''
            for c in range(16):
                s+= 'N' if ((r*7+c*3)%11==0) else 'd'
            rows.append(s)
    return rows
def tile_dirt():
    rows=[]
    for r in range(16):
        if r<2: rows.append('g'*16)
        elif r==2: rows.append('G'*16)
        else:
            s=''
            for c in range(16):
                s+= 'N' if ((r*5+c*7)%13==0) else 'd'
            rows.append(s)
    return rows
def tile_brick():
    rows=[]
    for r in range(16):
        if r%4==3: rows.append('m'*16); continue
        band=r//4
        mort = {7,15} if band%2==0 else {3,11}
        rows.append(''.join('m' if c in mort else 'b' for c in range(16)))
    return rows
QBLK = [
"oooooooooooooooo",
"oqqqqqqqqqqqqqqo",
"oqWqqqqqqqqqqWqo",
"oqqqqooooooqqqqo",
"oqqqooqqqqooqqqo",
"oqqqqqqqqqooqqqo",
"oqqqqqqqqooqqqqo",
"oqqqqqqooqqqqqqo",
"oqqqqqqooqqqqqqo",
"oqqqqqqqqqqqqqqo",
"oqqqqqqooqqqqqqo",
"oqqqqqqooqqqqqqo",
"oqqqqqqqqqqqqqqo",
"oqWqqqqqqqqqqWqo",
"oqqqqqqqqqqqqqqo",
"oooooooooooooooo",
]
EMPTYB = [
"oooooooooooooooo",
"oNNNNNNNNNNNNNNo",
"oNTNNNNNNNNNNTNo",
"oNNNNNNNNNNNNNNo",
]+["oNNNNNNNNNNNNNNo"]*8+[
"oNTNNNNNNNNNNTNo",
"oNNNNNNNNNNNNNNo",
"oNNNNNNNNNNNNNNo",
"oooooooooooooooo",
]
def tile_stair():
    rows=[]
    for r in range(16):
        s=''
        for c in range(16):
            if r<2 or c<2: ch='f'
            elif r>=14 or c>=14: ch='T'
            else: ch='t'
            s+=ch
        rows.append(s)
    return rows
def pipe(left,lip):
    rows=[]
    for r in range(16):
        s=''
        for c in range(16):
            gc = c if left else c+16          # column inside the 32px pipe
            if gc in (0,31): ch='Q'
            elif gc in (1,2,3): ch='P'
            elif gc in (4,5,6): ch='p'
            elif gc>=26: ch='Q'
            elif gc>=22: ch='G'
            else: ch='P'
            if lip and (r==0 or r==15) : ch='Q'
            s+=ch
        rows.append(s)
    return rows
def tile_pole():
    rows=[]
    for r in range(16):
        rows.append("......QPpQ......".replace('P','P'))
    return rows
def tile_poletop():
    return [
"......QQQQ......",
".....QpppPQ.....",
".....QpppPQ.....",
".....QPPPPQ.....",
"......QQQQ......",
]+["......QPpQ......"]*11
def tile_cbat():
    rows=[]
    for r in range(16):
        if r<6:
            s=''.join('b' if (c//4)%2==0 else '.' for c in range(16))
            if r==0: s=''.join('m' if (c//4)%2==0 else '.' for c in range(16))
        else:
            s='b'*16 if r<15 else 'm'*16
        rows.append(s)
    return rows
def tile_cdoor():
    rows=tile_brick()
    for r in range(16):
        row=list(rows[r])
        for c in range(16):
            dx=c-7.5
            if r>=5 and ((r>=9 and abs(dx)<=5) or (math.hypot(dx,r-9)<=5.2)):
                row[c]='K'
        rows[r]=''.join(row)
    return rows
add('t_ground',tile_ground()); add('t_dirt',tile_dirt()); add('t_brick',tile_brick())
add('t_qblock',QBLK); add('t_empty',EMPTYB); add('t_stair',tile_stair())
add('t_pipe_tl',pipe(True,True)); add('t_pipe_tr',pipe(False,True))
add('t_pipe_bl',pipe(True,False)); add('t_pipe_br',pipe(False,False))
add('t_pole',tile_pole()); add('t_poletop',tile_poletop())
add('t_cbat',tile_cbat()); add('t_cdoor',tile_cdoor())

# ---------------- cloud and bush (procedural) -----------------------------
def blob(w,h,circles,fill,shade,edge=None):
    g=blank(w,h)
    for (cx,cy,rad) in circles:
        for y in range(h):
            for x in range(w):
                if (x+0.5-cx)**2+(y+0.5-cy)**2<=rad*rad:
                    g[y][x]=fill
    # shade bottom pixels of every column & optional edge
    for x in range(w):
        ys=[y for y in range(h) if g[y][x]!='.']
        if ys:
            g[ys[-1]][x]=shade
            if len(ys)>1: g[ys[-2]][x]=shade if shade!=fill and False else g[ys[-2]][x]
    if edge:
        for y in range(h):
            for x in range(w):
                if g[y][x]==fill:
                    for dx,dy in ((1,0),(-1,0),(0,1),(0,-1)):
                        nx,ny=x+dx,y+dy
                        if not(0<=nx<w and 0<=ny<h) or g[ny][nx]=='.':
                            g[y][x]=edge; break
    return [''.join(r) for r in g]
add('cloud',blob(32,16,[(8,10,5.5),(16,7,7),(24,10,5.5),(16,11,5.5)],'W','c'),32,16)
add('bush',blob(48,16,[(9,11,6.5),(24,8,8.5),(39,11,6.5),(16,12,6),(32,12,6)],'l','G','G'),48,16)

# ---------------- emit ----------------------------------------------------
ORDER = ['t_ground','t_dirt','t_brick','t_qblock','t_empty','t_stair',
 't_pipe_tl','t_pipe_tr','t_pipe_bl','t_pipe_br','coin','t_pole','t_poletop',
 't_cbat','t_cdoor',
 'small_stand','small_run1','small_run2','small_jump',
 'super_stand','super_run1','super_run2','super_jump',
 'goomba','goomba_flat','koopa1','koopa2','shell','mush','flag',
 'heart_full','heart_empty','cloud','bush']

def idx(ch): return PAL[ch][0]
def emit():
    L=[]
    L.append("; ==========================================================================")
    L.append("; sprites.inc  -  GENERATED by tools/gen_art.py  (original team artwork)")
    L.append("; Bitmap format: db width, height, then width*height colour-index bytes")
    L.append("; (row by row, index 0 = transparent).  Edit the ASCII art in gen_art.py")
    L.append("; and re-run it to change a picture; the picture is repeated as a comment.")
    L.append("; ==========================================================================")
    L.append("")
    L.append("palette:                        ; VGA DAC values (6-bit R,G,B), entries 0-31")
    for i,(r,g,b) in enumerate(pal_dump()):
        L.append("        db %2d,%2d,%2d                  ; colour %d"%(r,g,b,i))
    L.append("PAL_COUNT   equ 32")
    L.append("")
    for name in ORDER:
        rows=SPR[name]; h=len(rows); w=len(rows[0])
        L.append("gfx_%s:"%name)
        L.append("        db %d, %d"%(w,h))
        for r in rows:
            vals=[idx(ch) if ch!='.' else 0 for ch in r]
            L.append("        db "+",".join(str(v) for v in vals)+"   ; "+r)
        L.append("")
    return "\n".join(L)

open('../src/sprites.inc','w').write(emit())

# preview
cols={i:rgb for k,(i,rgb) in PAL.items()}
cols[1]=SKY[1]
def render(rows,scale=6,bg=SKY[1]):
    h=len(rows); w=len(rows[0])
    im=Image.new('RGB',(w*scale,h*scale),bg)
    px=im.load()
    for y,r in enumerate(rows):
        for x,ch in enumerate(r):
            if ch=='.': continue
            c=cols[PAL[ch][0]]
            for yy in range(scale):
                for xx in range(scale):
                    px[x*scale+xx,y*scale+yy]=c
    return im
sheet=Image.new('RGB',(1500,1000),(40,40,40))
x=y=10; rowh=0
for name in ORDER:
    im=render(SPR[name],4)
    if x+im.width>1480: x=10; y+=rowh+10; rowh=0
    sheet.paste(im,(x,y)); x+=im.width+10; rowh=max(rowh,im.height)
sheet=sheet.crop((0,0,1500,y+rowh+10))
sheet.save('art_preview.png')
print("ok", len(ORDER),"bitmaps")
