"""Python port of CutoutRefiner guard logic (mirrors ImageService.swift) + synthetic checks.
Not the Swift code itself: it validates the algorithm/guards, not compilation."""
import numpy as np, sys
from collections import deque

def params(strength, short):
    s=max(0,min(2,strength))
    px=lambda f: max(1,int(round(short*f)))
    return dict(open=px(0.0015*(1+0.5*s)),close=px(0.0015),erode=px(0.0008*(1+s)),feather=px(0.0008),
        minComp=0.05,maxHole=0.004,minCov=0.04,maxCov=0.93,retain=0.7,largestShare=0.35)

def slide(m,r,fn):
    h,w=m.shape
    out=m.copy()
    for ax in (1,0):
        n=m.shape[ax]; res=out.copy()
        for i in range(n):
            lo,hi=max(0,i-r),min(n-1,i+r)
            sl=out[:,lo:hi+1] if ax==1 else out[lo:hi+1,:]
            v=fn(sl,axis=ax)
            if ax==1: res[:,i]=v
            else: res[i,:]=v
        out=res
    return out
erode=lambda m,r: slide(m,r,np.min)
dilate=lambda m,r: slide(m,r,np.max)

def components(m):
    h,w=m.shape; lab=-np.ones((h,w),int); sizes=[]
    for sy in range(h):
        for sx in range(w):
            if m[sy,sx] and lab[sy,sx]<0:
                i=len(sizes); lab[sy,sx]=i; q=deque([(sy,sx)]); c=0
                while q:
                    y,x=q.popleft(); c+=1
                    for ny,nx in ((y-1,x),(y+1,x),(y,x-1),(y,x+1)):
                        if 0<=ny<h and 0<=nx<w and m[ny,nx] and lab[ny,nx]<0:
                            lab[ny,nx]=i; q.append((ny,nx))
                sizes.append(c)
    return lab,sizes

def keep_sig(m,ratio):
    lab,sizes=components(m)
    if not sizes: return m
    th=max(sizes)*ratio
    out=m.copy()
    for i,sz in enumerate(sizes):
        if sz<th: out[lab==i]=0
    return out

def fill_holes(m,maxratio):
    h,w=m.shape; fg=m.sum(); limit=max(8,int(fg*maxratio))
    lab,sizes=components(m==0); out=m.copy()
    for i,sz in enumerate(sizes):
        reg=lab==i
        border=reg[0].any() or reg[-1].any() or reg[:,0].any() or reg[:,-1].any()
        if not border and sz<=limit: out[reg]=1
    return out

def plausible(m,p):
    fg=int(m.sum()); cov=fg/m.size
    if fg==0 or cov<p['minCov'] or cov>p['maxCov']: return False
    _,sizes=components(m)
    return max(sizes)*100>=int(p['largestShare']*100)*fg

def refine(mask,p):
    init=(mask>127).astype(np.uint8)
    if init.sum()==0 or not plausible(init,p): return None
    m=init
    m=dilate(erode(m,p['open']),p['open']); m=keep_sig(m,p['minComp'])
    m=erode(dilate(m,p['close']),p['close']); m=fill_holes(m,p['maxHole'])
    m=erode(m,p['erode']); m=keep_sig(m,p['minComp'])
    if m.sum()<init.sum()*p['retain'] or not plausible(m,p): m=init
    return m

def kmeans(pts,k=4,it=8):
    cs=[pts[0]]
    while len(cs)<k:
        d=np.min([((pts-c)**2).sum(1) for c in cs],axis=0); cs.append(pts[d.argmax()])
    cs=np.array(cs,float)
    for _ in range(it):
        a=np.argmin(((pts[:,None]-cs[None])**2).sum(2),1)
        for i in range(k):
            if (a==i).any(): cs[i]=pts[a==i].mean(0)
    a=np.argmin(((pts[:,None]-cs[None])**2).sum(2),1)
    rad=[np.sqrt(((pts[a==i]-cs[i])**2).sum(1).mean()) if (a==i).any() else 0 for i in range(k)]
    return cs,rad,a

def plausible_garment(m):
    h,w=m.shape; cnt=int(m.sum())
    if cnt==0: return False
    cov=cnt/m.size
    if cov<0.08 or cov>0.85: return False
    ys,xs=np.nonzero(m); cx=xs.mean()/w; cy=ys.mean()/h
    if not(0.25<=cx<=0.75 and 0.25<=cy<=0.75): return False
    bbox=(xs.max()-xs.min()+1)*(ys.max()-ys.min()+1)
    if cnt/bbox<0.25: return False
    _,sizes=components(m); return max(sizes)*100>=60*cnt

def bg_mask(img,strength=0):
    h,w,_=img.shape; band=max(3,min(w,h)//40)
    S=[];sd=[]
    for y in range(h):
        for x in range(w):
            if (x<band or x>=w-band or y<band or y>=h-band) and (x+y)%2==0:
                S.append(img[y,x]); d=[x,w-1-x,y,h-1-y]; sd.append(int(np.argmin(d)))
    S=np.array(S,float); sd=np.array(sd)
    cs,rad,a=kmeans(S)
    boost=1+0.15*strength; models=[]
    for i in range(4):
        cov=sum(1 for s in range(4) if (sd==s).sum()>0 and ((a==i)&(sd==s)).sum()/(sd==s).sum()>=0.15)
        if cov>=3: models.append((cs[i],min(42,max(22,1.8*rad[i]))*boost))
    if not models: return None
    imf=img.astype(float)
    ok=np.zeros((h,w),bool)
    for c,t in models: ok|=np.sqrt(((imf-c)**2).sum(2))<=t
    bg=np.zeros((h,w),bool); q=deque()
    def seed(y,x):
        if not bg[y,x] and ok[y,x]: bg[y,x]=True; q.append((y,x))
    for x in range(w): seed(0,x); seed(h-1,x)
    for y in range(h): seed(y,0); seed(y,w-1)
    while q:
        y,x=q.popleft()
        for ny,nx in ((y-1,x),(y+1,x),(y,x-1),(y,x+1)):
            if 0<=ny<h and 0<=nx<w and not bg[ny,nx] and ok[ny,nx] and np.sqrt(((imf[ny,nx]-imf[y,x])**2).sum())<=30:
                bg[ny,nx]=True; q.append((ny,nx))
    m=(~bg).astype(np.uint8)
    return m if plausible_garment(m) else None


def secondary(mask,img,strength=0):
    h,w=mask.shape; fgt=int(mask.sum())
    if fgt==0: return mask
    band=max(3,min(w,h)//40); B=[]
    for y in range(h):
        for x in range(w):
            if (x<band or x>=w-band or y<band or y>=h-band) and (x+y)%2==0: B.append(img[y,x])
    B=np.array(B,float); cs,rad,a=kmeans(B,4)
    boost=1+0.15*strength
    models=[(cs[i],min(45,max(24,1.8*rad[i]))*boost) for i in range(4) if (a==i).mean()>=0.03]
    if not models: return mask
    fs=img[mask>0].astype(float)[2::3]
    if len(fs)<100: return mask
    fc,_,fa=kmeans(fs,4)
    match=[any(np.linalg.norm(fc[i]-c)<=t for c,t in models) for i in range(4)]
    distinct=sum((fa==i).sum() for i in range(4) if not match[i])
    if distinct/len(fs)<0.15 or not any(match): return mask
    imf=img.astype(float); lab=np.argmin(((imf[:,:,None,:]-fc[None,None])**2).sum(3),2)
    cand=((mask>0)&np.array(match)[lab]).astype(np.uint8)
    r=max(1,min(w,h)//300); sm=dilate(erode(cand,r),r)
    L,sizes=components(sm); minc=max(6,min(w,h)//50); flagged=np.zeros_like(mask)
    for i,sz in enumerate(sizes):
        reg=L==i; border=int(reg[0].sum()+reg[-1].sum()+reg[:,0].sum()+reg[:,-1].sum())
        if sz*100>=fgt*3/2 and border>=minc: flagged[reg]=1
    if not flagged.any(): return mask
    grown=dilate(flagged,r+2); out=mask.copy(); out[(grown>0)&(cand>0)]=0
    return out if (mask.sum()-out.sum())*100<=fgt*60 else mask

rng=np.random.default_rng(1)
H,W=240,180
def bgimg(base=(215,205,185),noise=10):
    return np.clip(np.array(base)+rng.normal(0,noise,(H,W,3)),0,255).astype(np.uint8)
def iou(a,b): return (a&b).sum()/max(1,(a|b).sum())
fails=[]
def check(name,cond,info=""):
    print(("PASS" if cond else "FAIL"),name,info)
    if not cond: fails.append(name)

# A: maroon shirt touching left/right/bottom borders (old code ate it)
img=bgimg(); truth=np.zeros((H,W),np.uint8); truth[60:H,0:W]=1; img[truth>0]=(110,30,40)+rng.normal(0,6,(int(truth.sum()),3)).astype(int)
m=bg_mask(img); check("A garment touching border: not destroyed (None or IoU>0.85)", m is None or iou(m,truth)>0.85, "None->show original" if m is None else f"iou={iou(m,truth):.2f}")
# B: centered garment on textured bg
img=bgimg(); truth=np.zeros((H,W),np.uint8); truth[50:200,40:140]=1; img[truth>0]=(60,60,70)+rng.normal(0,5,(int(truth.sum()),3)).astype(int)
m=bg_mask(img); check("B centered garment segmented", m is not None and iou(m,truth)>0.9, f"iou={0 if m is None else iou(m,truth):.2f}")
r=refine(m*255,params(0,min(H,W))) if m is not None else None
check("B refine keeps >=90% area", r is not None and r.sum()>=0.9*truth.sum(), f"ratio={0 if r is None else r.sum()/truth.sum():.2f}")
# C: two separate pieces (jacket + pants) both kept
mk=np.zeros((H,W),np.uint8); mk[30:110,40:140]=255; mk[135:215,50:130]=255
r=refine(mk,params(0,min(H,W))); check("C two disconnected pieces preserved", r is not None and r.sum()>=0.9*(mk>0).sum(), f"ratio={0 if r is None else r.sum()/(mk>0).sum():.2f}")
# D: thin-structure mask collapses under opening -> must revert to initial
mk=np.zeros((H,W),np.uint8)
for x in range(20,160,6): mk[40:200,x:x+3]=255
mk[40:46,20:160]=255
p=params(2,min(H,W)); r=refine(mk,p)
check("D area collapse reverts to pre-refine mask", r is None or r.sum()>=0.7*(mk>0).sum(), f"ratio={0 if r is None else r.sum()/(mk>0).sum():.2f}")
# E: whole-image foreground -> None
check("E full-frame foreground -> original", refine(np.full((H,W),255,np.uint8),params(0,min(H,W))) is None)
# F: tiny speck -> None
mk=np.zeros((H,W),np.uint8); mk[100:104,100:104]=255
check("F tiny mask -> original", refine(mk,params(0,min(H,W))) is None)
# G: radii scale with image size
a,b=params(0,600),params(0,3000)
check("G radii scale with short side", b['open']>a['open'] and a['open']<=2 and b['erode']<=4, f"600px:{a['open']}/{a['erode']}  3000px:{b['open']}/{b['erode']}")
# H: white shoes on cream cloth: must not be shredded (None or mostly intact)
img=bgimg((225,218,205),6); truth=np.zeros((H,W),np.uint8); truth[80:170,30:150]=1; img[truth>0]=(245,245,243)+rng.normal(0,3,(int(truth.sum()),3)).astype(int)
img=np.clip(img,0,255).astype(np.uint8)
m=bg_mask(img); check("H low-contrast: None or intact (never shredded)", m is None or iou(m,truth)>0.8, "None->show original" if m is None else f"iou={iou(m,truth):.2f}")

# J: white shoes on textured wood patch (touching left/bottom borders) over cream cloth; wood is NOT on 3 sides
def noise(n,sd): return rng.normal(0,sd,(n,3))
img=bgimg((212,202,186),6); wood=np.zeros((H,W),np.uint8); wood[120:200,0:120]=1
img[wood>0]=np.clip(np.array((185,140,95))+noise(int(wood.sum()),14),0,255)
shoe=np.zeros((H,W),np.uint8); shoe[70:160,30:150]=1
img[shoe>0]=np.clip(np.array((250,250,248))+noise(int(shoe.sum()),3),0,255); img=img.astype(np.uint8)
m1=bg_mask(img)
stage1=m1 if m1 is not None else ((wood|shoe).astype(np.uint8))   # stage 1 keeps wood (<3 sides) -> simulate
m2=secondary(stage1,img)
print("   J stage1:", "None" if m1 is None else f"iou_shoe={iou(m1,shoe):.2f} wood_kept={((m1>0)&(wood>0)&(shoe==0)).sum()/max(1,(wood&(1-shoe)).sum()):.2f}")
wood_left=((m2>0)&(wood>0)&(shoe==0)).sum()/max(1,((wood>0)&(shoe==0)).sum())
check("J wood floor under shoes removed (<15% left) and shoes kept (>=90%)", wood_left<0.15 and ((m2>0)&(shoe>0)).sum()>=0.9*shoe.sum(), f"wood_left={wood_left:.2f} shoe_kept={((m2>0)&(shoe>0)).sum()/shoe.sum():.2f}")
# K: dark bag with light fur rug patch touching top/right borders
img=bgimg((200,190,170),6); fur=np.zeros((H,W),np.uint8); fur[0:120,60:W]=1
img[fur>0]=np.clip(np.array((238,232,222))+noise(int(fur.sum()),16),0,255)
bag=np.zeros((H,W),np.uint8); bag[70:190,50:130]=1
img[bag>0]=np.clip(np.array((70,40,35))+noise(int(bag.sum()),6),0,255); img=img.astype(np.uint8)
stage1=(bag|fur).astype(np.uint8)
m2=secondary(stage1,img)
fur_left=((m2>0)&(fur>0)&(bag==0)).sum()/((fur>0)&(bag==0)).sum()
check("K fur rug removed (<15% left) and bag kept (>=90%)", fur_left<0.15 and ((m2>0)&(bag>0)).sum()>=0.9*bag.sum(), f"fur_left={fur_left:.2f} bag_kept={((m2>0)&(bag>0)).sum()/bag.sum():.2f}")
# L: regression - whole garment same color as border-touching content, nothing distinct -> untouched
img=bgimg(); g=np.zeros((H,W),np.uint8); g[60:H,0:W]=1; img[g>0]=np.clip(np.array((110,30,40))+noise(int(g.sum()),6),0,255); img=img.astype(np.uint8)
m2=secondary(g,img); check("L garment touching border, single color: untouched", (m2==g).all())
# M: two-tone garment fully inside frame (navy body + cream collar) keeps both
img=bgimg((225,218,205),6); g=np.zeros((H,W),np.uint8); g[60:200,50:130]=1; col=np.zeros((H,W),np.uint8); col[60:90,50:130]=1
img[g>0]=np.clip(np.array((30,40,90))+noise(int(g.sum()),5),0,255); img[col>0]=np.clip(np.array((225,218,205))+noise(int(col.sum()),6),0,255); img=img.astype(np.uint8)
m2=secondary(g,img); check("M two-tone garment inside frame (collar not touching border) kept", m2.sum()>=0.97*g.sum(), f"kept={m2.sum()/g.sum():.2f}")
# I: gradient-less uniform bg, centered garment, refine stays close
print("FAILED:",fails if fails else "none"); sys.exit(1 if fails else 0)
