"""Rebuild the 26.12 App Store artwork on macOS with Pillow."""
from functools import lru_cache
from pathlib import Path
import hashlib, json, math, re
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ART = Path(__file__).resolve().parent
ROOT = ART.parents[2]
DEST = ROOT / 'Screenshots/AppStore/26.12'
FONTS = ART.parent / 'fonts'
SYS = Path('/System/Library/Fonts')
ICC = Path('/System/Library/ColorSync/Profiles/sRGB Profile.icc').read_bytes()

@lru_cache(None)
def font(f,size,zh):
 if zh:
  path=FONTS/'NotoSerifSC-Variable.ttf' if f!='sans' else SYS/'STHeiti Medium.ttc'
  o=ImageFont.truetype(str(path),size,index=0 if f!='sans' else 1)
  if f!='sans':o.set_variation_by_axes([550 if f=='italic' else 660])
  return o
 if f=='sans':return ImageFont.truetype(str(SYS/'Avenir Next.ttc'),size,index=2)
 if f=='italic':return ImageFont.truetype(str(SYS/'Supplemental/Baskerville.ttc'),size,index=5)
 o=ImageFont.truetype(str(FONTS/'SourceSerif4-Variable.ttf'),size)
 try:o.set_variation_by_axes([590,52])
 except (ValueError,OSError):pass
 return o
def motifs(im,kind,col,wide):
 w,h=im.size; d=ImageDraw.Draw(im)
 def p(x,y):return(round(x*w), round(y*h))
 def poly(v):d.polygon([p(x,y) for x,y in v],fill=col)
 def line(v,t):d.line([p(x,y) for x,y in v],fill=col,width=max(2,int(min(w,h)*t)))
 if kind=='tile':
  q=int(min(w,h)*.135); bx=int(w*(.91 if wide else .87));by=int(h*(.025 if wide else .23))
  for sx,sy in [(0,0),(-1,1),(0,1),(-1,2)]:
   x=bx+int(sx*q*1.08);y=by+int(sy*q*1.08);d.rounded_rectangle((x,y,x+q,y+q),radius=int(q*.18),fill=col)
  poly([(0,.89),(.16,.89),(.16,1),(0,1)])
 elif kind=='bars':
  for i in range(6):
   x=.025+i*.039;y=.88-i*.018
   poly([(x,y),(x+.024,y),(x+.024,1),(x,1)])
 elif kind=='bookmark':
  poly([(.86,0),(.935,0),(.935,.19),(.899,.155),(.86,.19)])
  line([(0,.965),(.32,.965)],.003)
 elif kind=='paper':
  poly([(0,.86),(1,.73),(1,1),(0,1)])
  for i in range(3):line([(.68,.98-i*.026),(1,.94-i*.026)],.002)
 elif kind=='dial':
  cx,cy=.98*w,.94*h;r=.38*min(w,h)
  for i in range(21):
   a=(168+i*5)*math.pi/180;z=.85 if i%5 else .73
   d.line([(cx+z*r*math.cos(a),cy+z*r*math.sin(a)),(cx+r*math.cos(a),cy+r*math.sin(a))],fill=col,width=max(2,int(w*.003)))
 elif kind=='steps':
  line([(0,.98),(.10,.98),(.10,.94),(.20,.94),(.20,.90),(.30,.9),(.30,.86),(.40,.86)],.008)
 elif kind=='plot':
  for i in range(10):
   x=.72+i*.035;line([(x,.78),(x,1)],.001)
  for j in range(6):line([(.72,.8+j*.04),(1,.8+j*.04)],.001)
 elif kind=='tabs':
  for i in range(3):
   poly([(.88+i*.04,.025*i),(.92+i*.04,.025*i),(.92+i*.04,.15+.025*i),(.88+i*.04,.15+.025*i)])
 elif kind=='moon':
  r=int(.17*min(w,h));cx,cy=int(w*.95),int(h*.93);d.ellipse((cx-r,cy-r,cx+r,cy+r),fill=col)
EMOJI=set('🎮🫶🥰🌈💬')
@lru_cache(None)
def emoji(glyph):
 path=ART/'emoji'/f'{ord(glyph):x}.png'
 if not path.exists():raise FileNotFoundError(f'Missing genuine Apple color emoji asset: {path}')
 return Image.open(path).convert('RGBA')
def mixedline(s,face,sz,zh,color):
 # Measure text runs with the original Pillow face; emoji use actual alpha bounds.
 runs=re.split('(['+''.join(EMOJI)+'])',s);x=0;parts=[];top=0;bottom=0
 for run in filter(None,runs):
  if run in EMOJI:
   g=emoji(run);metrics=json.loads((ART/'emoji/metrics.json').read_text())[run];scale=sz/512;gh=round(g.height*scale);gw=round(g.width*scale);g=g.resize((gw,gh),Image.Resampling.LANCZOS)
   gy=round(metrics['topFromBaseline']*scale);rect=(0,gy,gw,gy+gh);advance=metrics['advance']*scale;parts.append((x,rect,g,None));x+=advance
  else:
   assert not any(ord(c)>0xffff for c in run),f'Unrendered emoji: {run}'
   f=font(face,sz,zh and bool(re.search('[\u4e00-\u9fff]',run)));d=ImageDraw.Draw(Image.new('RGBA',(1,1)))
   rect=d.textbbox((0,0),run,font=f,anchor='ls');advance=d.textlength(run,font=f)
   parts.append((x,rect,run,f));x+=advance
  top=min(top,rect[1]);bottom=max(bottom,rect[3])
 left=min((x+r[0] for x,r,_,_ in parts),default=0);right=max((x+r[2] for x,r,_,_ in parts),default=0)
 pad=4;out=Image.new('RGBA',(math.ceil(right-left)+pad*2,math.ceil(bottom-top)+pad*2));d=ImageDraw.Draw(out)
 for x,r,obj,f in parts:
  if f is None:out.alpha_composite(obj,(round(x-left)+pad,r[1]-top+pad))
  else:d.text((x-left+pad,-top+pad),obj,font=f,fill=color,anchor='ls')
 bounds=out.getbbox();assert bounds,'Empty title line'
 return out.crop(bounds)
def drawtext(im,lines,box,color,face,zh,center,sz,wide):
 assert len(lines)==2,'Every final headline has exactly two editorial lines'
 x,y,bw,bh=box;initial=int(sz);sizes=[];rendered=[]
 for text in lines:
  low,high=14,initial
  while low<high:
   candidate=(low+high+1)//2
   if mixedline(text,face,candidate,zh,color).width<=bw:low=candidate
   else:high=candidate-1
  sizes.append(low);rendered.append(mixedline(text,face,low,zh,color))
 gap=round(min(sizes)*(.18 if zh else .16))
 while sum(r.height for r in rendered)+gap>bh:
  sizes=[n-1 for n in sizes];assert min(sizes)>14,'Headline cannot fit'
  rendered=[mixedline(text,face,n,zh,color) for text,n in zip(lines,sizes)]
  gap=round(min(sizes)*(.18 if zh else .16))
 total=sum(r.height for r in rendered)+gap
 yy=round(y+(bh-total)/2);bounds=[];mask=Image.new('L',im.size)
 for line in rendered:
  xx=round(x+(bw-line.width)/2) if center else x
  im.paste(line,(xx,yy),line);mask.paste(line.getchannel('A'),(xx,yy));bounds.append([xx,yy,xx+line.width,yy+line.height]);yy+=line.height+gap
 return {'size':sizes[0],'sizes':sizes,'lineBounds':bounds,'bounds':list(mask.getbbox()),'mask':mask}
def render(e):
 dev,l,ident=e['device'],e['locale'],e['id'];i=int(ident[:2])-1
 imgpath=ROOT/e['source'];shot=Image.open(imgpath).convert('RGBA')
 w,h=e['dimensions'];wide=w>h;zh=l=='zh-Hans';words=e['lines']
 bg,ink,accent,motif,f=e['style']
 im=Image.new('RGB',(w,h),bg);motifs(im,motif,accent,wide)
 # Portrait: alternate tall title over the picture and a closing caption below.
 # Wide: four editorial side titles, three top mastheads and two footer plates.
 if wide:
  if i in (2,4,6,8):
   tx,ty,tw,th=.047,.21,.25,.48
   bx,by,bw,bh=.32,.105,.65,.79
   center=False; size=h*.076
   if i==2:tx,tw=.025,.28
  elif i in (3,7):
   tx,ty,tw,th=.07,.79,.86,.17
   bx,by,bw,bh=.08,.035,.84,.715
   center=True;size=h*.074
  else:
   tx,ty,tw,th=.06,.035,.85,.18
   bx,by,bw,bh=.085,.245,.83,.713
   center=i==1; size=h*.086
 else:
  bottom=i in (3,7)
  tx,ty,tw,th=.09,(.79 if bottom else .047),.82,(.174 if bottom else .18)
  bx,by,bw,bh=.09,(.06 if bottom else .255),.82,(.69 if bottom else .696)
  center=i in (1,3,7,8);size=w*(.109 if zh else .113)
 scale=min(w*bw/shot.width,h*bh/shot.height); sw,sh=round(shot.width*scale),round(shot.height*scale)
 sx=int(w*bx+(w*bw-sw)/2);sy=int(h*by+(h*bh-sh)/2)
 shot=shot.resize((sw,sh),Image.Resampling.LANCZOS)
 shadow=Image.new('L',(w,h));shadow.paste(shot.getchannel('A'),(sx,sy+int(h*.007)));shadow=shadow.filter(ImageFilter.GaussianBlur(int(min(w,h)*.009))).point(lambda x:int(x*.23))
 im.paste((26,26,23),(0,0,w,h),shadow);im.paste(shot,(sx,sy),shot)
 title=drawtext(im,words,(int(tx*w),int(ty*h),int(tw*w),int(th*h)),ink,f,zh,center,size,wide)
 sourceMask=Image.new('L',(w,h));sourceMask.paste(shot.getchannel('A'),(sx,sy))
 if ImageChops.multiply(title['mask'],sourceMask).getbbox():raise ValueError(f'Headline overlaps native panel: {dev}/{l}/{ident}')
 if min(sx,sy)<0 or sx+sw>w or sy+sh>h:raise ValueError('Native panel extends outside canvas')
 for x0,y0,x1,y1 in title['lineBounds']:
  if min(x0,y0)<0 or x1>w or y1>h:raise ValueError('Title cropped by canvas')
 dst=DEST/'posters'/dev/l/(ident+'-26.12.png');dst.parent.mkdir(exist_ok=True,parents=True);im.save(dst,icc_profile=ICC,compress_level=5)
 return dict(device=dev,locale=l,scene=ident,title='|'.join(words),titleLines=words,titleBounds=title['bounds'],lineBounds=title['lineBounds'],source=str(imgpath.relative_to(ROOT)),sourceSHA256=hashlib.sha256(imgpath.read_bytes()).hexdigest(),file=str(dst.relative_to(ROOT)),sha256=hashlib.sha256(dst.read_bytes()).hexdigest(),dimensions=[w,h],deviceArea=round(sw*sh/w/h,4),fontPixels=title['size'],lineFontPixels=title['sizes'],frame=[sx,sy,sw,sh])

if __name__ == '__main__':
 for entry in json.loads((ART/'posters.json').read_text()):
  record = render(entry)
  if record['sha256'] != entry['sha256']:
   raise ValueError(f"Unexpected pixels in {record['file']}")
