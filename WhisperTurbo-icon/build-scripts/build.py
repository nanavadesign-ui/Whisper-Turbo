import os, json, shutil, cairosvg
from PIL import Image
from geom import *
OUT="/home/claude/whisper/WhisperTurbo-icon"
K=0.18                                  # same 10.2° lean as Translator Turbo
def lean(p,cy=512):
    q=Path(); pen=q.getPen()
    for v,pts in p.segments:
        pp=[(x+K*(cy-y),y) for x,y in pts]
        pen.closePath() if v=="closePath" else getattr(pen,v)(*pp)
    return q
def mv(p,dx):
    q=Path(); pen=q.getPen()
    for v,pts in p.segments:
        pp=[(x+dx,y) for x,y in pts]
        pen.closePath() if v=="closePath" else getattr(pen,v)(*pp)
    return q
def bar(cx,h,w,cy=512): return stadium((cx,cy-h/2+w/2),(cx,cy+h/2-w/2),w)
def ibeam(cx,h,w,serif,cy=512):
    return union(bar(cx,h,w,cy),stadium((cx-serif,cy-h/2+w/2),(cx+serif,cy-h/2+w/2),w),stadium((cx-serif,cy+h/2-w/2),(cx+serif,cy+h/2-w/2),w))

def geometry(W=94,G=46,hs=(262,530,356),CH=604,CW=48,SER=54,CGAP=64):
    xs=[0,W+G,2*(W+G)]
    bars=[lean(bar(x,h,W)) for x,h in zip(xs,hs)]
    caret=lean(ibeam(xs[-1]+W/2+CGAP+CW/2+SER-CW/2,CH,CW,SER))
    b=union(*bars,caret).bounds
    dx=512-(b[0]+b[2])/2
    return [mv(p,dx) for p in bars], mv(caret,dx), union(*bars,caret).bounds

BARS,CARET,_=geometry()
b=union(*BARS,CARET).bounds
print("content bbox",[round(v) for v in b],"width %",round((b[2]-b[0])/10.24,1),"height %",round((b[3]-b[1])/10.24,1))
# small-size master (16–32 px): fewer, fatter strokes so the shapes survive pixels
SB,SC,_=geometry(W=132,G=60,hs=(330,620,430),CH=660,CW=84,SER=60,CGAP=70)

MODES={
 "dark":   dict(bg=("#2A1A5C","#0B0620"), wave=("#8F6BFF","#FF4F96"), caret="#FFC93C"),
 "light":  dict(bg=("#FAF8FF","#E6E0FA"), wave=("#6C3BFF","#FF3D8B"), caret="#FFB800"),
 "tinted-dark": dict(bg=("#2C2C30","#0E0E10"), wave=("#9A9AA0","#CFCFD4"), caret="#FFFFFF"),
 "tinted-light":dict(bg=("#FFFFFF","#E8E8EC"), wave=("#55555B","#2C2C30"), caret="#8E8E93"),
}
def D(p,s=1,dx=0,dy=0): return to_d(p,s,s,dx,dy)
def grad(c,gid="w"):
    return (f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="{b[0]:.0f}" y1="0" x2="{b[2]-180:.0f}" y2="0">'
            f'<stop offset="0" stop-color="{c[0]}"/><stop offset="1" stop-color="{c[1]}"/></linearGradient>')
def bgdef(c): return f'<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{c[0]}"/><stop offset="1" stop-color="{c[1]}"/></linearGradient>'
HEAD='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
def flat(mode,bars=BARS,caret=CARET,s=1,dx=0,dy=0,bg=True):
    m=MODES[mode]
    o=HEAD+f'<title>Whisper Turbo · {mode}</title><defs>{bgdef(m["bg"])}{grad(m["wave"])}</defs>'
    if bg: o+='<rect id="bg" width="1024" height="1024" fill="url(#bg)"/>'
    o+='<g id="layer-1-wave">'+"".join(f'<path fill="url(#w)" d="{D(p,s,dx,dy)}"/>' for p in bars)+'</g>'
    o+=f'<path id="layer-2-caret" fill="{m["caret"]}" d="{D(caret,s,dx,dy)}"/></svg>'
    return o
def w(path,txt):
    os.makedirs(os.path.dirname(path),exist_ok=True); open(path,"w",encoding="utf-8").write(txt)
def png(txt,path,size):
    os.makedirs(os.path.dirname(path),exist_ok=True); cairosvg.svg2png(bytestring=txt.encode(),write_to=path,output_width=size)

if os.path.exists(OUT): shutil.rmtree(OUT)
# 1) Icon Composer layers (macOS 26 / iOS 26): bg + 2 flat layers, per appearance
for mode,sub in (("dark",""),("light","light/"),("tinted-dark","tinted/")):
    m=MODES[mode]; L=f"{OUT}/1-icon-composer-layers/{sub}"
    w(L+"bg.svg",HEAD+f'<title>bg</title><defs>{bgdef(m["bg"])}</defs><rect id="bg" width="1024" height="1024" fill="url(#bg)"/></svg>')
    w(L+"layer-1-wave.svg",HEAD+f'<title>layer-1-wave</title><defs>{grad(m["wave"])}</defs><g id="layer-1-wave">'+"".join(f'<path fill="url(#w)" d="{D(p)}"/>' for p in BARS)+'</g></svg>')
    w(L+"layer-2-caret.svg",HEAD+f'<title>layer-2-caret</title><path id="layer-2-caret" fill="{m["caret"]}" d="{D(CARET)}"/></svg>')
# 2) flat full-bleed masters + opaque 1024 PNG (no mask, no shadow, no alpha)
for mode in MODES:
    w(f"{OUT}/2-flat-master-svg/whisper-turbo-icon-{mode}.svg",flat(mode))
png(flat("dark"),f"{OUT}/3-png/whisper-turbo-icon-1024-opaque.png",1024)
Image.open(f"{OUT}/3-png/whisper-turbo-icon-1024-opaque.png").convert("RGB").save(f"{OUT}/3-png/whisper-turbo-icon-1024-opaque.png")
png(flat("light"),f"{OUT}/3-png/whisper-turbo-icon-1024-opaque-light.png",1024)
Image.open(f"{OUT}/3-png/whisper-turbo-icon-1024-opaque-light.png").convert("RGB").save(f"{OUT}/3-png/whisper-turbo-icon-1024-opaque-light.png")

# 3) classic macOS (before 26): shape baked in, Big Sur grid — 824 squircle in 1024, transparent margin, soft shadow
def squircle_d(x0,y0,S,n=5.0,N=256):
    import math
    pts=[]
    for i in range(N):
        t=2*math.pi*i/N; c,s=math.cos(t),math.sin(t)
        pts.append((x0+S/2+S/2*abs(c)**(2/n)*(1 if c>=0 else -1), y0+S/2+S/2*abs(s)**(2/n)*(1 if s>=0 else -1)))
    return "M"+" L".join(f"{x:.1f} {y:.1f}" for x,y in pts)+"Z"
def legacy(mode,small=False):
    m=MODES[mode]; S=824; o=100; sc=S/1024
    bars,caret=(SB,SC) if small else (BARS,CARET)
    sq=squircle_d(o,o,S)
    inner=flat(mode,bars,caret,sc,o,o,bg=False)
    inner=inner[inner.index("<g id"):inner.rindex("</svg>")]
    return (HEAD+f'<title>Whisper Turbo macOS {mode}</title><defs>{bgdef(m["bg"])}'
            f'<linearGradient id="w" gradientUnits="userSpaceOnUse" x1="{o+b[0]*sc:.0f}" y1="0" x2="{o+(b[2]-180)*sc:.0f}" y2="0"><stop offset="0" stop-color="{m["wave"][0]}"/><stop offset="1" stop-color="{m["wave"][1]}"/></linearGradient>'
            f'<filter id="sh" x="-10%" y="-10%" width="120%" height="125%"><feDropShadow dx="0" dy="10" stdDeviation="10" flood-color="#000" flood-opacity="0.30"/></filter>'
            f'<linearGradient id="hl" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.10"/><stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient></defs>'
            f'<path d="{sq}" fill="url(#bg)" filter="url(#sh)"/><path d="{sq}" fill="url(#hl)"/>'
            f'<path d="{sq}" fill="none" stroke="#FFFFFF" stroke-opacity="0.08" stroke-width="2"/>{inner}</svg>')
w(f"{OUT}/4-macos-classic/whisper-turbo-macos.svg",legacy("dark"))
w(f"{OUT}/4-macos-classic/whisper-turbo-macos-small-16-32.svg",legacy("dark",True))
SET=f"{OUT}/4-macos-classic/AppIcon.appiconset"
imgs=[]
spec=[(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)]
for pt,sc_ in spec:
    px=pt*sc_; fn=f"icon_{pt}x{pt}{'@2x' if sc_==2 else ''}.png"
    png(legacy("dark",small=px<=32),f"{SET}/{fn}",px); imgs.append(dict(idiom="mac",size=f"{pt}x{pt}",scale=f"{sc_}x",filename=fn))
w(f"{SET}/Contents.json",json.dumps(dict(images=imgs,info=dict(version=1,author="xcode")),indent=2))
big=Image.open(f"{SET}/icon_512x512@2x.png").convert("RGBA")
big.save(f"{OUT}/4-macos-classic/WhisperTurbo.icns",format="ICNS")
png(legacy("dark"),f"{OUT}/3-png/whisper-turbo-macos-shaped-1024.png",1024)
print("ok")
