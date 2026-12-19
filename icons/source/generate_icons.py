import math, io, json, cairosvg
from PIL import Image, ImageFilter, ImageChops
OUT='/home/claude/StayPlay/icons'
P=dict(ink='#0B0A1A', indigo='#2E1A86', violet='#6D3BF5', magenta='#C13CD8', pink='#F0508F', coral='#FF8A65', white='#FFFFFF')

def squircle(cx,cy,half,n=5.0,steps=720):
    pts=[]
    for i in range(steps):
        t=2*math.pi*i/steps
        c,s=math.cos(t),math.sin(t)
        x=half*math.copysign(abs(c)**(2/n),c); y=half*math.copysign(abs(s)**(2/n),s)
        pts.append(f"{cx+x:.2f},{cy+y:.2f}")
    return "M"+" L".join(pts)+" Z"

def appleRect(x0,y0,size,R=300,n=4.2,steps=90):
    # straight edges + superellipse corner patches (continuous curvature look)
    x1,y1=x0+size,y0+size
    def corner(cx,cy,sx,sy,rev):
        pts=[]
        for i in range(steps+1):
            t=(math.pi/2)*i/steps
            px=R*(1-math.cos(t)**(2/n)); py=R*(1-math.sin(t)**(2/n))
            pts.append((cx+sx*px,cy+sy*py))
        return pts[::-1] if rev else pts
    pts=[]
    pts+=corner(x0,y0,1,1,False)
    pts+=corner(x1,y0,-1,1,True)
    pts+=corner(x1,y1,-1,-1,False)
    pts+=corner(x0,y1,1,-1,True)
    return "M"+" L".join(f"{x:.2f},{y:.2f}" for x,y in pts)+" Z"
SQ=appleRect(100,100,824)
# glyph geometry
SH_W=64           # shackle stroke
BODY=(300,452,724,792,92)  # x0,y0,x1,y1,r
shackle=f"M{512-140},{BODY[1]+10} V372 A140,140 0 0 1 {512+140},372 V{BODY[1]+10}"
# rounded play triangle (centroid shifted for optical balance)
cx,cy,h=530,624,216
w=h*0.88
tri=[(cx-w/3*1.0- 6,cy-h/2),(cx+w*2/3-6,cy),(cx-w/3-6,cy+h/2)]
def rtri(pts,r):
    # rounded polygon path via quadratic corners
    d=""
    n=len(pts)
    for i in range(n):
        p0,p1,p2=pts[i-1],pts[i],pts[(i+1)%n]
        def mv(a,b,dist):
            L=math.hypot(b[0]-a[0],b[1]-a[1]); return (a[0]+(b[0]-a[0])*dist/L, a[1]+(b[1]-a[1])*dist/L)
        a=mv(p1,p0,r); b=mv(p1,p2,r)
        d+=("M" if i==0 else "L")+f"{a[0]:.2f},{a[1]:.2f} Q{p1[0]:.2f},{p1[1]:.2f} {b[0]:.2f},{b[1]:.2f} "
    return d+"Z"
TRI=rtri(tri,36)
bx0,by0,bx1,by1,br=BODY
def rrect(x0,y0,x1,y1,r):
    return f"M{x0+r},{y0} H{x1-r} Q{x1},{y0} {x1},{y0+r} V{y1-r} Q{x1},{y1} {x1-r},{y1} H{x0+r} Q{x0},{y1} {x0},{y1-r} V{y0+r} Q{x0},{y0} {x0+r},{y0} Z"
BODYP=rrect(*BODY)

GRAD=f'''<linearGradient id="bg" x1="180" y1="120" x2="860" y2="940" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="{P['indigo']}"/><stop offset="0.42" stop-color="{P['violet']}"/>
  <stop offset="0.74" stop-color="{P['pink']}"/><stop offset="1" stop-color="{P['coral']}"/></linearGradient>
<radialGradient id="glow" cx="360" cy="200" r="620" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#B9A6FF" stop-opacity="0.30"/><stop offset="1" stop-color="#ffffff" stop-opacity="0"/></radialGradient>
<radialGradient id="vign" cx="512" cy="512" r="560" gradientUnits="userSpaceOnUse">
  <stop offset="0.6" stop-color="#000000" stop-opacity="0"/><stop offset="1" stop-color="#140630" stop-opacity="0.18"/></radialGradient>
<linearGradient id="lockfill" x1="0" y1="300" x2="0" y2="800" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#F1EAFF"/></linearGradient>
<linearGradient id="trifill" x1="420" y1="520" x2="640" y2="740" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="{P['violet']}"/><stop offset="1" stop-color="{P['pink']}"/></linearGradient>'''

def svg(body, defs=GRAD, extra_defs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs>{defs}{extra_defs}</defs>{body}</svg>'

L_BG=f'<path d="{SQ}" fill="url(#bg)"/><path d="{SQ}" fill="url(#glow)"/><path d="{SQ}" fill="url(#vign)"/><path d="{SQ}" fill="none" stroke="#ffffff" stroke-opacity="0.18" stroke-width="3"/>'
L_GLYPH=f'<path d="{shackle}" fill="none" stroke="url(#lockfill)" stroke-width="{SH_W}" stroke-linecap="round"/><path d="{BODYP}" fill="url(#lockfill)"/>'
L_TRI=f'<path d="{TRI}" fill="url(#trifill)"/>'

def render(s,size=1024):
    png=cairosvg.svg2png(bytestring=s.encode(),output_width=size,output_height=size)
    return Image.open(io.BytesIO(png)).convert('RGBA')

def shadow(layer,blur,offset,opacity,color=(10,4,40)):
    a=layer.split()[3].point(lambda v:int(v*opacity))
    sh=Image.new('RGBA',layer.size,color+(0,)); sh.putalpha(a)
    sh=sh.filter(ImageFilter.GaussianBlur(blur))
    out=Image.new('RGBA',layer.size,(0,0,0,0)); out.paste(sh,(0,offset),sh); return out

def master(size=1024):
    S=2048  # supersample
    bg=render(svg(L_BG),S); gl=render(svg(L_GLYPH),S); tr=render(svg(L_TRI),S)
    # inner tri shadow (inset feel): darker under-tri
    canvas=Image.new('RGBA',(S,S),(0,0,0,0))
    canvas.alpha_composite(shadow(bg,28,20,0.45))
    canvas.alpha_composite(bg)
    canvas.alpha_composite(shadow(gl,36,24,0.35,(40,6,80)))
    canvas.alpha_composite(gl)
    canvas.alpha_composite(tr)
    # keep shadow inside 1024 grid
    return canvas.resize((size,size),Image.LANCZOS)

full=master(1024)
# master SVG (browser) with filters
filt='''<filter id="ds" x="-10%" y="-10%" width="120%" height="130%"><feDropShadow dx="0" dy="10" stdDeviation="14" flood-color="#0A0428" flood-opacity="0.45"/></filter>
<filter id="gs" x="-20%" y="-20%" width="140%" height="150%"><feDropShadow dx="0" dy="12" stdDeviation="18" flood-color="#28064F" flood-opacity="0.35"/></filter>'''
master_svg=svg(f'<g filter="url(#ds)">{L_BG}</g><g filter="url(#gs)">{L_GLYPH}</g>{L_TRI}',extra_defs=filt)
open(f'{OUT}/source/app-icon.svg','w').write(master_svg)

# --- menubar template (18pt grid, viewBox 0 0 18 18) ---
def s18(v): return v
mb_body=(3.6,8.0,14.4,16.2,2.2)
mx0,my0,mx1,my1,mr=mb_body
mtri=[(7.3,9.55),(11.75,12.1),(7.3,14.65)]
mb_shackle="M5.9,8.4 V6.1 A3.1,3.1 0 0 1 12.1,6.1 V8.4"
menubar_svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 18 18">
<path d="{mb_shackle}" fill="none" stroke="#000" stroke-width="1.75" stroke-linecap="round"/>
<path fill="#000" fill-rule="evenodd" d="{rrect(*mb_body)} {rtri(mtri,0.9)}"/></svg>'''
open(f'{OUT}/source/menubar.svg','w').write(menubar_svg)
def render_mb(px):
    big=render_any(menubar_svg,px*8).resize((px,px),Image.LANCZOS)
    r,g,b,a=big.split(); z=Image.new('L',big.size,0)
    return Image.merge('RGBA',(z,z,z,a))
def render_any(s,size):
    png=cairosvg.svg2png(bytestring=s.encode(),output_width=size,output_height=size)
    return Image.open(io.BytesIO(png)).convert('RGBA')

# --- app iconset ---
sizes=[(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)]
cache={}
for pt,sc in sizes:
    px=pt*sc
    im=full if px==1024 else full.resize((px,px),Image.LANCZOS)
    if px<=64: im=im.filter(ImageFilter.UnsharpMask(radius=0.6,percent=60,threshold=0))
    cache[px]=im
    name=f'icon_{pt}x{pt}'+('@2x' if sc==2 else '')+'.png'
    im.save(f'{OUT}/{name}',optimize=True)
full.save(f'{OUT}/StayPlay.icns',sizes=[(16,16),(32,32),(64,64),(128,128),(256,256),(512,512),(1024,1024)])
render_mb(18).save(f'{OUT}/menubar.png',optimize=True)
render_mb(36).save(f'{OUT}/menubar@2x.png',optimize=True)

# --- web ---
W=f'{OUT}/web'
# full-bleed (no margin) icon for touch/maskable
def bleed(size,maskable=False):
    S=2048
    bgsq=f'<rect width="1024" height="1024" fill="url(#bg)"/><rect width="1024" height="1024" fill="url(#glow)"/>'
    scale=0.80 if maskable else 1.0
    g=f'<g transform="translate(512 512) scale({scale*1.12}) translate(-512 -522)">{L_GLYPH}{L_TRI}</g>'
    bg=render(svg(bgsq),S); gl=render(svg(f'<g transform="translate(512 512) scale({scale*1.12}) translate(-512 -522)">{L_GLYPH}</g>'),S)
    tr=render(svg(f'<g transform="translate(512 512) scale({scale*1.12}) translate(-512 -522)">{L_TRI}</g>'),S)
    c=bg.copy(); c.alpha_composite(shadow(gl,36,24,0.35,(40,6,80))); c.alpha_composite(gl); c.alpha_composite(tr)
    return c.resize((size,size),Image.LANCZOS)
bleed(180).convert('RGB').save(f'{W}/apple-touch-icon.png',optimize=True)
full.resize((192,192),Image.LANCZOS).save(f'{W}/icon-192.png',optimize=True)
full.resize((512,512),Image.LANCZOS).save(f'{W}/icon-512.png',optimize=True)
bleed(512,True).convert('RGB').save(f'{W}/maskable-512.png',optimize=True)
ico=[full.resize((s,s),Image.LANCZOS).filter(ImageFilter.UnsharpMask(0.6,60,0)) for s in (48,)]
ico[0].save(f'{W}/favicon.ico',sizes=[(16,16),(32,32),(48,48)])
# favicon.svg: simplified (no filters), dark-mode stroke ring
fav=f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="100 100 824 824"><defs>{GRAD}</defs>
<style>.ring{{stroke:#000;stroke-opacity:.0}}@media (prefers-color-scheme:dark){{.ring{{stroke:#fff;stroke-opacity:.22}}}}</style>
<path d="{SQ}" fill="url(#bg)"/><path d="{SQ}" fill="url(#glow)"/><path class="ring" d="{SQ}" fill="none" stroke-width="10"/>
<g transform="translate(512 512) scale(1.12) translate(-512 -522)">{L_GLYPH}{L_TRI}</g></svg>'''
open(f'{W}/favicon.svg','w').write(fav)
json.dump(P,open('/tmp/iconwork/p.json','w'))
print('done')
