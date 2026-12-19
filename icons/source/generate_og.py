from PIL import Image, ImageDraw, ImageFont, ImageFilter
import numpy as np
W,H=1200,630; S=2
w,h=W*S,H*S
yy,xx=np.mgrid[0:h,0:w].astype(np.float32)
base=np.zeros((h,w,3),np.float32)+np.array([11,10,26],np.float32)
def glow(cx,cy,r,col,a):
    d=np.sqrt((xx-cx)**2+(yy-cy)**2)/r
    m=np.clip(1-d,0,1)**2.2*a
    return m[...,None]*(np.array(col,np.float32)-base)
base+=glow(300*S,300*S,560*S,(109,59,245),0.62)
base+=glow(380*S,470*S,380*S,(240,80,143),0.30)
base+=glow(1150*S,40*S,500*S,(46,26,134),0.45)
# subtle grain
base+=np.random.default_rng(1).normal(0,1.6,(h,w,1))
img=Image.fromarray(np.clip(base,0,255).astype(np.uint8)).convert('RGBA')
icon=Image.open('/home/claude/StayPlay/icons/icon_512x512@2x.png').resize((440*S,440*S),Image.LANCZOS)
img.alpha_composite(icon,(70*S,95*S))
d=ImageDraw.Draw(img)
F='/usr/share/fonts/opentype/inter/'
title=ImageFont.truetype(F+'InterDisplay-Bold.otf',128*S)
tag=ImageFont.truetype(F+'InterDisplay-Medium.otf',38*S)
pill=ImageFont.truetype(F+'Inter-SemiBold.otf',20*S)
x=540*S
# pill
ptxt='macOS menu bar utility'
bw=d.textlength(ptxt,font=pill)+44*S
ov=Image.new('RGBA',img.size,(0,0,0,0)); ImageDraw.Draw(ov).rounded_rectangle((x,160*S,x+bw,202*S),radius=21*S,fill=(255,255,255,20),outline=(185,166,255,110),width=2*S); img.alpha_composite(ov); d=ImageDraw.Draw(img)
d.text((x+22*S,181*S),ptxt,font=pill,fill=(205,196,255),anchor='lm')
# title with gradient
tl=Image.new('L',img.size,0); ImageDraw.Draw(tl).text((x-6*S,320*S),'StayPlay',font=title,fill=255,anchor='ls')
grad=np.zeros((h,w,3),np.float32)
t=np.clip((xx-x)/(560*S),0,1)[...,None]
c0=np.array([255,255,255]);c1=np.array([233,222,255]);c2=np.array([255,184,200])
grad=np.where(t<0.6,c0+(c1-c0)*(t/0.6),c1+(c2-c1)*((t-0.6)/0.4))
gi=Image.fromarray(grad.astype(np.uint8)).convert('RGBA'); gi.putalpha(tl)
img.alpha_composite(gi)
d=ImageDraw.Draw(img)
d.text((x,388*S),'Your media keys. Your player.',font=tag,fill=(201,195,230),anchor='ls')
d.text((x,440*S),'Always.',font=tag,fill=(255,138,101),anchor='ls')
img=img.resize((W,H),Image.LANCZOS).convert('RGB')
img.save('/home/claude/StayPlay/icons/web/og-image.png',optimize=True)
