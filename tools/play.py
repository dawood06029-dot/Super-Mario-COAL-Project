#!/usr/bin/env python3
"""play.py - drive DOSBox under Xvfb: python3 play.py script.txt outdir
script lines:  wait S | key K | down K | up K | shot NAME | hold K S"""
import subprocess, sys, os, time, shutil
script=sys.argv[1]; out=sys.argv[2]; com=sys.argv[3] if len(sys.argv)>3 else '/home/claude/proj/src/MARIO.COM'
os.makedirs(out,exist_ok=True)
d='/tmp/dbx'; shutil.rmtree(d,ignore_errors=True); os.makedirs(d)
shutil.copy(com,d+'/MARIO.COM')
open(d+'/t.conf','w').write(f"""[sdl]
fullscreen=false
output=surface
windowresolution=640x400
[dosbox]
machine=vgaonly
[cpu]
core=normal
cycles={os.environ.get('CYCLES','max')}
[mixer]
nosound=true
[autoexec]
mount c {d}
c:
MARIO.COM
#EXITLINE
""")
env=dict(os.environ,SDL_AUDIODRIVER='dummy',DISPLAY=':77')
xv=subprocess.Popen(['Xvfb',':77','-screen','0','800x600x24'])
time.sleep(1)
db=subprocess.Popen(['dosbox','-conf',d+'/t.conf'],env=env,stdout=open('/tmp/dbx.log','w'),stderr=subprocess.STDOUT)
time.sleep(3)
def sh(*a): subprocess.run(list(a),env=env)
for line in open(script):
    p=line.split()
    if not p or p[0].startswith('#'): continue
    c=p[0]
    if c=='wait': time.sleep(float(p[1]))
    elif c=='key': sh('xdotool','key',p[1])
    elif c=='down': sh('xdotool','keydown',p[1])
    elif c=='up': sh('xdotool','keyup',p[1])
    elif c=='hold': sh('xdotool','keydown',p[1]); time.sleep(float(p[2])); sh('xdotool','keyup',p[1])
    elif c=='shot':
        sh('import','-window','root','-crop','640x400+80+100','+repage',f'{out}/{p[1]}.png')
db.terminate(); time.sleep(.5); xv.terminate()
