# The macOS menu bar extra's icon: the needle-free glyph (menu-bar.svg from seam_mark.py) in black and clear,
# as template images the system tints for a light or dark menu bar and for the item's selected state, and the
# same with a dot at the top right for unread chats, the glyph cut away around it.
# Writes MenuBarIcon.imageset and MenuBarIconUnread.imageset (18 pt, @1x and @2x) into <out_dir>.
# Usage: menu_bar_icon.py <svg_dir> <out_dir>
# Needs python3 with Pillow, and Chrome (google-chrome, or Google Chrome.app on a Mac) to rasterise the SVG.
import json,os,shutil,subprocess,sys,tempfile
from PIL import Image, ImageDraw
SVG_DIR,OUT=sys.argv[1],sys.argv[2]
PT=18          # the icon's side in points: the menu bar is 24 pt high (Apple HIG, "The menu bar")
MARGIN=.04     # clear space around the glyph, as a fraction of its side
DOT=(14.5,3.5) # the unread dot's centre, in points from the top left
DOT_R=3.2      # its radius, in points
CUT=1.3        # clear ring between the dot and the glyph, in points
BIG=1024

def chrome():
    for c in (os.environ.get('CHROME'),'google-chrome','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'):
        if c and (shutil.which(c) or os.path.exists(c)): return c
    sys.exit('Chrome not found: set CHROME')

def rasterise(name):
    tmp=tempfile.mkdtemp(); prof=tempfile.mkdtemp(); shot=os.path.join(tmp,'shot.png')
    open(os.path.join(tmp,'page.html'),'w').write(
        f'<html><body style="margin:0;background:transparent"><img src="file://{os.path.abspath(SVG_DIR)}/{name}.svg" '
        f'width="{BIG}" height="{BIG}"></body></html>')
    subprocess.run([chrome(),'--headless=new','--no-sandbox','--disable-gpu','--no-first-run','--hide-scrollbars',
        '--allow-file-access-from-files',f'--user-data-dir={prof}','--default-background-color=00000000',
        f'--window-size={BIG},{BIG}','--virtual-time-budget=5000',f'--screenshot={shot}',f'file://{tmp}/page.html'],
        capture_output=True,timeout=120)
    if not os.path.exists(shot): sys.exit('Chrome did not render '+name)
    im=Image.open(shot).convert('RGBA'); shutil.rmtree(tmp); shutil.rmtree(prof); return im

def tight(im):
    # the glyph alone, centred on a square with MARGIN around it
    x0,y0,x1,y1=im.getbbox(); side=max(x1-x0,y1-y0); pad=int(side*MARGIN); full=side+2*pad
    sq=Image.new('RGBA',(full,full),(0,0,0,0))
    sq.paste(im.crop((x0,y0,x1,y1)),(pad+(side-(x1-x0))//2,pad+(side-(y1-y0))//2))
    return sq.resize((BIG,BIG),Image.LANCZOS)

def with_dot(im):
    k=BIG/PT; cx,cy=DOT[0]*k,DOT[1]*k; r=DOT_R*k; c=(DOT_R+CUT)*k
    out=im.copy(); alpha=out.getchannel('A')
    ImageDraw.Draw(alpha).ellipse((cx-c,cy-c,cx+c,cy+c),fill=0)
    out.putalpha(alpha)
    ImageDraw.Draw(out).ellipse((cx-r,cy-r,cx+r,cy+r),fill=(0,0,0,255))
    return out

def imageset(name,im):
    d=os.path.join(OUT,name+'.imageset'); os.makedirs(d,exist_ok=True)
    images=[]
    for scale in (1,2):
        f=f'{name}@{scale}x.png' if scale>1 else f'{name}.png'
        im.resize((PT*scale,PT*scale),Image.LANCZOS).save(os.path.join(d,f))
        images.append({'filename':f,'idiom':'mac','scale':f'{scale}x'})
    json.dump({'images':images,'info':{'author':'xcode','version':1},
               'properties':{'template-rendering-intent':'template'}},
              open(os.path.join(d,'Contents.json'),'w'),indent=2)
    open(os.path.join(d,'Contents.json'),'a').write('\n')

glyph=tight(rasterise('menu-bar'))
imageset('MenuBarIcon',glyph)
imageset('MenuBarIconUnread',with_dot(glyph))
print('menu bar icons written to',OUT)
