import sys,time
from geo import *
W,Hh=3400,2400; AZ=math.radians(float(__import__('os').environ.get('AZ','15'))); V=np.array([.80,.47,5600.,2.0,13000.,2560.,W,Hh,170.])
hx=lambda s:np.array([(int(s[i:i+2],16)/255)**2.2 for i in(1,3,5)])
# snow: shade, light; bands: tones (0 smooth); tree: shade, light, clump shade, clump light; cap: snow on trees; sky: top..horizon; air; lake far, near
ST={
 'gouache':dict(glint='#eaf7fb',floor=('#1d4146','#2f5f52'),snow=('#b4c8ea','#fffdf8'),bands=4,soft=.35,tree=('#163c42','#3f7a55','#1c4650','#5d9560'),cap=None,sky=['#4f93cf','#8fc0e4','#d9e9ef'],air='#c3dbec',lake=('#9ccbe2','#155a8f','#3fb3bf'),cloud=('#b9cfe6','#ffffff'),shadow='#6f8cc4',sun=(.72,.36),size=1.,mist=.42,ink='#17305c',dist=8500),
 'golden':dict(glint='#ffe2a8',floor=('#232f54','#4b4a5e'),litw=-.42,snow=('#aeb0e6','#fff3e0'),bands=5,soft=.6,tree=('#1d2b4f','#8a6552','#26365c','#b98358'),cap=None,sky=['#6f86c4','#e8a898','#ffd9a0'],air='#f3c3a4',lake=('#f4b48f','#3d5a99','#7f9fc0'),cloud=('#c98fa6','#fff0cf'),shadow='#6a69b4',sun=(.92,.22),size=1.,mist=.6,ink='#2c2350',dist=6500),
 'poster':dict(glint='#f6e3b8',floor=('#0e3345','#164a55'),snow=('#9cc3da','#fff8e6'),bands=3,soft=.05,tree=('#0b2a3b','#256a68','#0e3346','#3b8574'),cap=None,sky=['#1f6f8f','#5fb0b0','#f6d9a4'],air='#a9d0c8',lake=('#8fd0c4','#0f5f80','#3aa7a6'),cloud=('#f6e3b8','#fdf3dc'),shadow='#4f8db4',sun=(.8,.3),size=1.45,mist=.5,ink='#0f2f42',dist=7500),
 'frost':dict(glint='#ffffff',floor=('#4a7196','#6f95b3'),snow=('#d6e3f4','#ffffff'),bands=3,soft=.5,tree=('#3f658b','#7ba0bb','#4a7196','#93b3c8'),cap=None,sky=['#b7d3ea','#d9e8f3','#fbf4ec'],air='#e6eff7',lake=('#cfe4f0','#5d96c4','#8cc7d9'),cloud=('#dfeaf4','#ffffff'),shadow='#a6bfdf',sun=(.74,.36),size=1.15,mist=.5,ink='#23456f',dist=6500)}
rng=np.random.default_rng(7)
def noise(shape,cells):
    n=0
    for k,c in enumerate(cells):
        a=rng.random((shape[0]//c+3,shape[1]//c+3)); im=Image.fromarray((a*255).astype(np.uint8)).resize((shape[1],shape[0]),Image.BICUBIC); n=n+(np.asarray(im)/255.-.5)/2**k
    return n.astype(np.float32)
MS=4.; mw,mh=int(HN.shape[1]*SN/MS),int(HN.shape[0]*SN/MS)
def masks():
    a,b=Image.new('L',(mw,mh),0),Image.new('L',(mw,mh),0); da,db=ImageDraw.Draw(a),ImageDraw.Draw(b)
    for f in F:
        p=f['properties']
        for l in raw(f):
            c=[((x-nox)/MS,(y-noy)/MS) for x,y in l]
            if p['layer']=='lifts': db.line(c,fill=255,width=5)
            elif 'glade' not in (p.get('name') or '').lower(): da.line(c,fill=255,width=3)
    dist=distance_transform_edt(np.asarray(a)==0)*MS
    global AWAY; AWAY=gaussian_filter(np.clip((dist-300)/1500,0,1),60).astype(np.float32)
    return np.maximum(np.clip((38+20*noise((mh,mw),[40,18])-dist)/7+.5,0,1),gaussian_filter((np.asarray(b)>0).astype(np.float32),.8)).astype(np.float32)
clear=masks(); mead=gaussian_filter(noise((mh,mw),[130,60]),6)
SHORE=np.zeros((2,2),np.float32)
lb,n=label(np.abs(HF-1897)<1.5); LAKE=(lb==np.argmax(np.bincount(lb.ravel())[1:])+1).astype(np.float32)
SHORE=distance_transform_edt(LAKE>0).astype(np.float32)*SF
@njit
def at(M,x,y,ox,oy,s):
    i=int((x-ox)/s+.5); j=int((y-oy)/s+.5)
    if i<0 or j<0 or j>=M.shape[0] or i>=M.shape[1]: return 0.
    return M[j,i]
@njit
def lake(x,y): return at(LAKE,x,y,fox,foy,SF)>0
@njit
def band(k,n,soft):
    if n==0: return k
    v=k*n; i=math.floor(v); t=v-i; t=min(1.,max(0.,(t-(1-soft))/max(soft,1e-3))); return min(1.,(i+t)/(n-1)) if n>1 else k
@njit
def airy(x,y,d,h,L,mist):
    a=1-math.exp(-(max(d-3200,0.)/L)**1.25)
    m=mist*math.exp(-max(h-1880.,0.)/170.)*min(1.,max(0.,(d-3600)/4500)) # mist lies in the far valleys
    w=at(AWAY,x,y,nox,noy,MS) if (nox<x<nox+AWAY.shape[1]*MS and noy<y<noy+AWAY.shape[0]*MS) else 1.
    f=mist*w*min(1.,max(.35,1.25-(h-1850.)/750.)) if d<9000 else 0.
    return 1-(1-a)*(1-min(.9,m))*(1-min(.93,f))
@njit(parallel=True)
def land(D,sky,snow,air,floor,clear,lk,glint,bands,soft,sunx,suny,L,mist,n1,n2):
    o=np.zeros((Hh,W,3),np.float32); sz=math.sqrt(max(.05,1-sunx*sunx-suny*suny))
    for r in prange(Hh):
        for c in range(W):
            d=D[r,c]
            if d>1e8:
                t=min(1.,r/430.); o[r,c]=sky[0]+(sky[1]-sky[0])*min(1,t*2) if t<.5 else sky[1]+(sky[2]-sky[1])*(t*2-1); continue
            s=V[0]/(1+max(d,0.)/V[4]); u=(c-W/2)/s+V[8]; x,y=xy(u,d,AZ); h=height(x,y)
            if lake(x,y):
                sh=bil(SHORE,(x-fox)/SF,(y-foy)/SF); t=min(1.,max(0.,(d-8500)/19000))
                q=lk[1]+(lk[0]-lk[1])*(t**1.4) # deep water, and the sky in it further off
                w=math.exp(-sh/330.)*(1-t)**.5; q=q+(lk[2]-q)*w # shallow by the shore
                if sh<42: q=q+(snow[1]-q)*.75
                q=q*(1+.10*math.tanh(6*n1[r,c//3]))
                a=1-math.exp(-max(d-17000,0)/17000); o[r,c]=q*(1-a)+air*a; continue
            e=14. if d<9000 else 90.
            a0,b0=xy(u-e,d,AZ);a1,b1=xy(u+e,d,AZ);a2,b2=xy(u,d-e,AZ);a3,b3=xy(u,d+e,AZ)
            nx=-(height(a1,b1)-height(a0,b0))/(2*e)*2.1; ny=(height(a3,b3)-height(a2,b2))/(2*e)*2.1; l=math.sqrt(nx*nx+ny*ny+1)
            k=(-nx*sunx+ny*suny+sz)/l; k=(k-.12)/.78+n1[r,c]*.22+n2[r,c]*.10; k=band(min(.999,max(0.,k)),bands,soft)
            cl=bil(clear,(x-nox)/MS,(y-noy)/MS) if (nox<x<nox+clear.shape[1]*MS-8 and noy<y<noy+clear.shape[0]*MS-8) else 0.
            wd=(1-cl)*min(1.,max(0.,(2790-h)/110.)); kp=k if cl<.5 else .35+.65*k # pistes are never the darkest snow
            q=snow[0]+(snow[1]-snow[0])*kp; fl=floor[0]+(floor[1]-floor[0])*min(1.,max(0.,k*.8+n1[r,c]*.5)); q=q+(fl-q)*wd; a=airy(x,y,d,h,L,mist); o[r,c]=q*(1-a)+air*a
    return o
@njit
def put(img,r,c,col,a):
    if 0<=r<Hh and 0<=c<W: img[r,c]=img[r,c]*(1-a)+col*a
@njit
def forest(img,D,X,Y,R,clear,mead,tree,cap,hascap,shad,air,L,mist,size,sunx,litw,ph):
    n=0
    for i in range(len(X)):
        u,d=X[i],Y[i]; x,y=xy(u,d,AZ)
        if at(clear,x,y,nox,noy,MS)>.35: continue
        z=height(x,y)
        if lake(x,y): continue
        m=at(mead,x,y,nox,noy,MS); dens=.96-max(0.,(z-2600)/220)-max(0.,m)*.8
        if d>9000: dens=.85-max(0.,(z-2500)/300)
        if R[i,0]>dens: continue
        sx,sy=pj(u,d,z,V); c=int(sx); r=int(sy)
        if c<0 or c>=W or r<2 or r>Hh+60: continue
        if D[min(max(r-1,0),Hh-1),c]<d-(60 if d<9000 else 500): continue
        s=V[0]/(1+max(d,0.)/V[4]); h=max(4.,(50. if d<9000 else 78.)*size*s*(.72+.56*R[i,1])); w=h*.27; a=airy(x,y,d,z,L,mist)
        if a>.93 or R[i,3]<(a-.45)*1.1: continue
        if ph==0:
            K=int(h*1.15*max(.5,sunx*1.2))
            for k in range(K):
                q=k/K; ww=w*(1-q)*.8+.5; yy=r+int(k*.16)-1
                for v in range(-int(ww*.5),int(ww*.5)+1): 
                    if 0<=yy+v<Hh and 0<=c+k<W and at(clear,*xy((c+k-W/2)/s+V[8],D[yy+v,c+k],AZ),nox,noy,MS)>.5: put(img,yy+v,c+k,shad*(1-a)+air*a,.42*(1-a))
            continue
        n+=1; cl=.5+.5*math.tanh(m*9+(R[i,2]-.5)*.9); dk=tree[0]*(1-cl)+tree[2]*cl; lt=tree[1]*(1-cl)+tree[3]*cl; H=int(h)
        for k in range(H):
            q=k/h; tier=(q*3.)%1. if q<.999 else 1.; ww=w*((.12+.88*q)*(.60+.40*tier)); yy=r-H+k
            for v in range(-int(ww+1),int(ww+1)+1):
                cov=min(1.,ww+.5-abs(v)); 
                if cov<=0: continue
                t=v/(ww+.01); col=lt if t<litw+.3*(tier-.5) else dk
                if hascap and t<.25 and tier<.42 and q>.05 and R[i,3]>.25: col=cap
                put(img,yy,c+v,col*(1-a)+air*a,cov)
    return n
def water(img,D,st):
    """Light and shade on the lake: brush strokes, thin and close far off, longer near, thickest under the sun."""
    g=np.random.default_rng(11); lk=np.zeros(D.shape,bool); ys,xs=np.nonzero((D<1e8)&(D>8000)); u=(xs-W/2)*(1+D[ys,xs]/V[4])/V[0]+V[8]; X=MX-u*math.cos(AZ)+(D[ys,xs]-3000)*math.sin(AZ); Y=MY-u*math.sin(AZ)-(D[ys,xs]-3000)*math.cos(AZ)
    i=((X-fox)/SF+.5).astype(int); j=((Y-foy)/SF+.5).astype(int); ok=(i>=0)&(j>=0)&(j<LAKE.shape[0])&(i<LAKE.shape[1]); lk[ys[ok],xs[ok]]=(SHORE[j[ok],i[ok]]>110); rows=np.nonzero(lk.any(1))[0]; top,bot=rows[0],rows[-1]
    gl,dk=hx(st['glint']),hx(st['lake'][1])*.72; sunx=W*.17
    for n in range(2600):
        t=g.random()**1.35; y=top+3+t*(bot-top-6); bright=g.random()<.72; spread=W*(.030+.085*t)
        x=g.normal(sunx,spread) if bright and g.random()<.8 else g.uniform(0,W); L=(7+70*t)*g.uniform(.45,1.5); h=max(.9,L*.055*g.uniform(.7,1.3)); near=math.exp(-((x-sunx)/(spread*1.5))**2)
        al=(.25+.7*near)*(.55+.45*t) if bright else .30*(.4+.6*t); col=gl if bright else dk
        x0,x1=int(max(0,x-L)),int(min(W,x+L+1)); y0,y1=int(max(0,y-h-2)),int(min(Hh,y+h+3))
        if x1<=x0: continue
        yy,xx=np.mgrid[y0:y1,x0:x1]; q=(xx-x)/L; bend=np.sin(q*2.4+n)*h*.6; half=h*np.clip(1-q*q,0,1)**.8; a=(np.clip(half-np.abs(yy-y-bend)+.5,0,1)*al*lk[y0:y1,x0:x1])[...,None]
        img[y0:y1,x0:x1]=img[y0:y1,x0:x1]*(1-a)+col*a
def clouds(img,D,st,seed):
    """Heaps with flat feet, drawn as shapes, behind everything."""
    g=np.random.default_rng(seed); lo,hi=hx(st['cloud'][0]),hx(st['cloud'][1]); sky=D>1e8; poster=st is ST['poster']
    yy,xx=np.mgrid[0:Hh,0:W]
    horizon=np.where(sky.any(0),sky.sum(0),0)
    for cx,cy,s in [(520,190,1.),(1240,130,.6),(2500,150,.8),(3180,215,1.05),(2830,290,.42),(150,330,.5)]:
        if poster:
            for k in range(3):
                w=s*(330-70*k); y=cy+k*26*s; x=cx+(k-1)*70*s; q=np.abs(xx-x)/w; m=sky&(q<1)&(np.abs(yy-y)<11*s*np.sqrt(np.clip(1-q**4,0,1))); img[m]=lo if k==2 else hi
            continue
        foot=cy+38*s; x0,x1=int(max(0,cx-420*s)),int(min(W,cx+420*s)); y0,y1=int(max(0,cy-230*s)),int(min(Hh,foot+20)); sub=(slice(y0,y1),slice(x0,x1)); X,Y=xx[sub],yy[sub]
        puffs=[(cx+t*235*s,foot-s*(18+(1-abs(t)**1.5)*g.uniform(60,110)),s*(38+62*(1-abs(t)))) for t in np.linspace(-1,1,9)+g.uniform(-.06,.06,9)]
        body=np.zeros(X.shape); light=np.zeros(X.shape)
        for px,py,r in puffs:
            body=np.maximum(body,np.clip((r-np.hypot(X-px,Y-py))/1.5,0,1)); body=np.maximum(body,np.clip((r*.9-np.abs(X-px))/1.5,0,1)*(Y>py))
            light=np.maximum(light,np.clip((r*.86-np.hypot(X-px+r*.16*np.sign(st['sun'][0]),Y-py+r*.2))/(3+r*.10),0,1))
        body*=np.clip((foot-Y)/1.5,0,1)*sky[sub]; fade=np.clip((foot-Y)/(60*s),.55,1); col=lo+(hi-lo)*light[...,None]; al=(.95*body*fade)[...,None]; img[sub]=img[sub]*(1-al)+col*al
def paint(name):
    st=ST[name]; C=lambda k:np.stack([hx(c) for c in st[k]]); air=hx(st['air'])
    D=depth(V,AZ); n1,n2=noise((Hh,W),[220,90]),noise((Hh,W),[34,14])
    img=land(D,C('sky'),C('snow'),air,C('floor'),clear,C('lake'),hx(st['glint']),st['bands'],st['soft'],*st['sun'],st['dist'],st['mist'],n1,n2); water(img,D,st); clouds(img,D,st,3)
    if name=='golden': # the sun low on the left, its light in the air
        yy,xx=np.mgrid[0:Hh,0:W]; r=np.hypot(xx-250,(yy-300)*1.15); g=np.exp(-r/520)[...,None]*.75; img=img*(1-g)+hx('#fff0c8')*g
    hw=W/2/V[0]*1.05
    def sc(y0,y1,st_):
        k=1+max(y1,0)/V[4]; X,Y=np.meshgrid(np.arange(-hw*k,hw*k,st_)+V[8],np.arange(y0,y1,st_)); return X.ravel()+rng.uniform(-.5,.5,X.size)*st_,Y.ravel()+rng.uniform(-.5,.5,X.size)*st_
    z=st['size']; a=sc(-1500,9000,20*z); b=sc(9000,20000,58*z); X,Y=np.r_[a[0],b[0]],np.r_[a[1],b[1]]; o=np.argsort(-Y); X,Y=X[o],Y[o]; R=rng.random((len(X),4)); cap=hx(st['cap'] or '#ffffff')
    for ph in(0,1): n=forest(img,D,X,Y,R,clear,mead,C('tree'),cap,st['cap'] is not None,hx(st['shadow']),air,st['dist'],st['mist'],z,st['sun'][0],st.get('litw',-.12),ph)
    # light through the air, from the sun's side
    if name in('golden','gouache','frost'):
        yy,xx=np.mgrid[0:Hh,0:W]; an=np.arctan2(yy+420,xx+260); ph=noise((1,4096),[90,30])[0] if 0 else np.interp(np.linspace(0,1,4096),np.linspace(0,1,34),rng.random(34)); q=np.clip((ph[(an/1.6*4095).astype(int).clip(0,4095)]-.5)*2.4,0,1)
        g=(q*np.exp(-np.hypot(xx+260,yy+420)/1500)*{'golden':1.15,'gouache':.55,'frost':.45}[name])[...,None]; img=1-(1-np.clip(img,0,1))*(1-np.clip(g*hx('#fff0c8' if name=='golden' else '#ffffff'),0,.8))
    img=np.clip(img,0,1)**(1/2.2); Image.fromarray((img*255).astype(np.uint8)).save(f'g-{name}.png'); np.save('D.npy',D); return n
if __name__=='__main__':
    t=time.time(); print(sys.argv[1],paint(sys.argv[1]),'trees',round(time.time()-t))
