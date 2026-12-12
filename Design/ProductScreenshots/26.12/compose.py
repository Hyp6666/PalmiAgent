"""Rebuild the 26.12 App Store artwork on macOS from framed Device Hub captures.

Use Pillow 13.0.0 with FreeType 2.14.3 and zlib-ng for byte-identical PNG exports.
"""
from functools import lru_cache
from io import BytesIO
from pathlib import Path
import hashlib, json, math, re
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ART = Path(__file__).resolve().parent
ROOT = ART.parents[2]
DEST = ROOT / 'Screenshots/AppStore/26.12'
FONTS = ART.parent / 'fonts'
SYS = Path('/System/Library/Fonts')
ICC = Path('/System/Library/ColorSync/Profiles/sRGB Profile.icc').read_bytes()

@lru_cache(96)
def font(f,size,zh):
 # Older Duo reasoning screenshots in the 26.12 manifest use the original sans faces.
 if f=='sans':
  return ImageFont.truetype(str(SYS/('STHeiti Medium.ttc' if zh else 'Avenir Next.ttc')),size,index=1 if zh else 2)
 if f not in ('serif','italic','display'):
  raise ValueError(f'Unknown cover typeface: {f}')
 if zh:
  o=ImageFont.truetype(str(FONTS/'NotoSerifSC-Variable.ttf'),size)
  expected='Noto Serif SC'
  o.set_variation_by_axes([{'display':710,'serif':660,'italic':550}[f]])
 elif f=='italic':
  o=ImageFont.truetype(str(SYS/'Supplemental/Baskerville.ttc'),size,index=5)
  expected='Baskerville'
  if o.getname()[1]!='SemiBold Italic':raise ValueError('Expected Baskerville SemiBold Italic')
 else:
  o=ImageFont.truetype(str(FONTS/'SourceSerif4-Variable.ttf'),size)
  expected='Source Serif 4'
  o.set_variation_by_axes([650 if f=='display' else 590,52])
 if o.getname()[0]!=expected:raise ValueError(f'Expected {expected}, got {o.getname()}')
 return o
def motifs(im,kind,col,wide,frame):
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
  poly([(0,.808),(1,.73),(1,1),(0,1)])
 elif kind=='dial':
  # Wrap a quarter dial around the device corner. Keep the ticks off the bezel.
  x,y,fw,fh=frame
  corner=min(fw,fh)*(.06 if wide else .157)
  cx,cy=x+fw-corner,y+fh-corner
  margin=min(w-x-fw,h-y-fh, min(w,h)*.075)
  for i in range(17):
   a=math.radians(i*90/16)
   r1=corner+.2*margin
   r2=corner+(.8 if not i%4 else .5)*margin
   d.line([(cx+r*math.cos(a),cy+r*math.sin(a)) for r in (r1,r2)],fill=col,width=max(2,int(min(w,h)*.0035)))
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
def type_runs(s,face,sz,zh):
 # A mixed headline keeps its Latin face even when it shares a line with Chinese.
 mixed=zh and re.search(r'[\u3400-\u9fff]',s)
 pattern='(['+''.join(sorted(EMOJI))+']'+(r'|[A-Za-z0-9]+(?:[’.-][A-Za-z0-9]+)*' if mixed else '')+')'
 for run in filter(None,re.split(pattern,s)):
  if run in EMOJI:
   yield run,None
   continue
  if any(ord(c)>0xffff for c in run):raise ValueError(f'Unrendered glyph: {run}')
  cjk=bool(mixed and not re.search('[A-Za-z0-9]',run))
  # Optical compensation for the smaller cap height next to a Han character.
  n=round(sz*1.09) if mixed and not cjk else sz
  yield run,font(face,n,cjk)
def mixedline(s,face,sz,zh,color):
 x=0;parts=[];top=0;bottom=0
 for run,f in type_runs(s,face,sz,zh):
  if f is None:
   g=emoji(run);metrics=json.loads((ART/'emoji/metrics.json').read_text())[run];scale=sz/512;gh=round(g.height*scale);gw=round(g.width*scale);g=g.resize((gw,gh),Image.Resampling.LANCZOS)
   gy=round(metrics['topFromBaseline']*scale);rect=(0,gy,gw,gy+gh);advance=metrics['advance']*scale;parts.append((x,rect,g,None));x+=advance
  else:
   d=ImageDraw.Draw(Image.new('RGBA',(1,1)))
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
 if not 1<=len(lines)<=2 or not all(s.strip() for s in lines):raise ValueError('Use one or two nonempty lines')
 x,y,bw,bh=box;initial=int(sz);sizes=[];rendered=[]
 for text in lines:
  low,high=14,initial
  while low<high:
   candidate=(low+high+1)//2
   if mixedline(text,face,candidate,zh,color).width<=bw:low=candidate
   else:high=candidate-1
  sizes.append(low);rendered.append(mixedline(text,face,low,zh,color))
 gap=round(min(sizes)*(.18 if zh else .16))*(len(lines)-1)
 while sum(r.height for r in rendered)+gap>bh:
  sizes=[n-1 for n in sizes];assert min(sizes)>14,'Headline cannot fit'
  rendered=[mixedline(text,face,n,zh,color) for text,n in zip(lines,sizes)]
  gap=round(min(sizes)*(.18 if zh else .16))*(len(lines)-1)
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
 im=Image.new('RGB',(w,h),bg)
 # Portrait: alternate tall title over the picture and a closing caption below.
 # Wide: four editorial side titles, three top mastheads and two footer plates.
 if wide:
  if i in (2,4,6,8):
   tx,ty,tw,th=.047,.21,.25,.48
   bx,by,bw,bh=.32,.105,.65,.79
   center=False; size=h*.076
   if i==2:tx,tw=.025,.28
   if i in (4,6):
    tx,tw=.036,.265
    size=h*(.076 if zh else .081)
  elif i in (3,7):
   tx,ty,tw,th=.07,.79,.86,.17
   bx,by,bw,bh=.08,.035,.84,.715
   center=True;size=h*.074
   if len(words)==1:
    ty,th=.815,.144
    by,bh=.033,.765
    size=h*(.081 if zh else .089)
  else:
   tx,ty,tw,th=.06,.035,.85,.18
   bx,by,bw,bh=.085,.245,.83,.713
   center=i==1; size=h*.086
   if len(words)==1:
    ty,th=.026,.135
    by,bh=.181,.778
    size=h*(.093 if zh else .102)
 else:
  bottom=i in (3,7)
  tx,ty,tw,th=.09,(.79 if bottom else .047),.82,(.174 if bottom else .18)
  bx,by,bw,bh=.09,(.06 if bottom else .255),.82,(.69 if bottom else .696)
  center=i in (1,3,7,8);size=w*(.109 if zh else .113)
  if len(words)==1:
   ty,th=(.837 if bottom else .035),.134
   by,bh=(.049 if bottom else .192),.755
   size=w*(.124 if zh else .132)
 scale=min(w*bw/shot.width,h*bh/shot.height); sw,sh=round(shot.width*scale),round(shot.height*scale)
 sx=int(w*bx+(w*bw-sw)/2);sy=int(h*by+(h*bh-sh)/2)
 motifs(im,motif,accent,wide,(sx,sy,sw,sh))
 shot=shot.resize((sw,sh),Image.Resampling.LANCZOS)
 shadow=Image.new('L',(w,h));shadow.paste(shot.getchannel('A'),(sx,sy+int(h*.007)));shadow=shadow.filter(ImageFilter.GaussianBlur(int(min(w,h)*.009))).point(lambda x:int(x*.23))
 im.paste((26,26,23),(0,0,w,h),shadow);im.paste(shot,(sx,sy),shot)
 title=drawtext(im,words,(int(tx*w),int(ty*h),int(tw*w),int(th*h)),ink,f,zh,center,size,wide)
 sourceMask=Image.new('L',(w,h));sourceMask.paste(shot.getchannel('A'),(sx,sy))
 if ImageChops.multiply(title['mask'],sourceMask).getbbox():raise ValueError(f'Headline overlaps native panel: {dev}/{l}/{ident}')
 if min(sx,sy)<0 or sx+sw>w or sy+sh>h:raise ValueError('Native panel extends outside canvas')
 for x0,y0,x1,y1 in title['lineBounds']:
  if min(x0,y0)<0 or x1>w or y1>h:raise ValueError('Title cropped by canvas')
 dst=DEST/'posters'/dev/l/(ident+'-26.12.png')
 encoded=BytesIO()
 im.save(encoded,format='PNG',icc_profile=ICC,compress_level=5)
 digest=hashlib.sha256(encoded.getbuffer()).hexdigest()
 if 'sha256' in e and e['sha256']!=digest:
  raise ValueError(f'Unexpected PNG for {dst.name}. Check the source, fonts and Pillow version.')
 dst.parent.mkdir(exist_ok=True,parents=True)
 dst.write_bytes(encoded.getbuffer())
 faces=[[{'text':r,'font':o.getname()[0] if o else 'Apple Color Emoji','px':o.size if o else n}
         for r,o in type_runs(s,f,n,zh)] for s,n in zip(words,title['sizes'])]
 return dict(device=dev,locale=l,scene=ident,title='|'.join(words),titleLines=words,titleBounds=title['bounds'],lineBounds=title['lineBounds'],source=str(imgpath.relative_to(ROOT)),sourceSHA256=hashlib.sha256(imgpath.read_bytes()).hexdigest(),file=str(dst.relative_to(ROOT)),sha256=digest,dimensions=[w,h],deviceArea=round(sw*sh/w/h,4),fontPixels=title['size'],lineFontPixels=title['sizes'],typeRuns=faces,frame=[sx,sy,sw,sh])

if __name__ == '__main__':
 for entry in json.loads((ART/'posters.json').read_text()):
  render(entry)
