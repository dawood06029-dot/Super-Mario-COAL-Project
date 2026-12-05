# builds the readable 60x12 level text used in mario.asm and checks Section 5.15
W,H=60,12
g=[['.']*W for _ in range(H)]
pits=[(24,26),(47,48)]
for c in range(W):
    if any(a<=c<=b for a,b in pits): continue
    g[10][c]='G'; g[11][c]='D'
def put(c,r,ch): g[r][c]=ch
put(10,6,'M')
for c,ch in zip(range(15,20),'BQBQB'): put(c,6,ch)
for c in (23,24,25,26): put(c,7,'o')
put(13,8,'o'); put(33,8,'o'); put(5,9,'o')
for c in (30,): 
    put(c,8,'[');put(c+1,8,']');put(c,9,'(');put(c+1,9,')')
put(34,6,'Q')
put(38,7,'[');put(39,7,']')
for r in (8,9): put(38,r,'(');put(39,r,')')
for c,ch in zip(range(41,46),'BBMBB'): put(c,6,ch)
for c in (42,43,44): put(c,3,'o')
for c in (47,48,49): put(c,7,'o')
for i,c in enumerate(range(51,55)):
    for r in range(9-i,10): put(c,r,'S')
put(POLE:=57,2,'F')
for r in range(3,9): put(57,r,'P')
put(57,9,'X')
put(58,7,'r');put(59,7,'r');put(58,8,'c');put(59,8,'c');put(58,9,'c');put(59,9,'d')
rows=[''.join(r) for r in g]
for r in rows: assert len(r)==W
txt=''.join(rows)
print("; ruler  0         1         2         3         4         5")
print(";        012345678901234567890123456789012345678901234567890123456789")
out=[]
for i,r in enumerate(rows):
    out.append('        db      "%s"      ; row %2d'%(r,i))
    print(out[-1])
open('map_rows.inc','w').write('\n'.join(out)+'\n')
print('coins',txt.count('o'),'Q',txt.count('Q'),'M',txt.count('M'),'B',txt.count('B'))
