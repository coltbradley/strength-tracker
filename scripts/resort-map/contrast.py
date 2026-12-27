# how far pistes stand out from the woods beside them, on the picture a phone shows (1/3 size)
import sys; from style import *
D=np.load('D.npy'); r,c=np.mgrid[0:Hh:6,0:W:6]; 
sys.stdout.flush(); lin=lambda im:((np.asarray(im)/255.)**2.2)@np.array([.2126,.7152,.0722])
U=[];Wd=[]
rngp=np.random.default_rng(1)
for f in F:
    if f['properties']['layer']=='lifts': continue
    for l in raw(f):
        p=along(l,40)
        if len(p)<4: continue
        t=np.gradient(p,axis=0); n=np.c_[-t[:,1],t[:,0]]/np.hypot(*t.T)[:,None]
        q,d=scr(p,V,AZ); U+=list(q[seen(q,d,D,45)])
        for s in(-85,85):
            z=p+n*s; ok=np.array([at(clear,x,y,nox,noy,MS)<.05 for x,y in z]); q,d=scr(z,V,AZ); Wd+=list(q[seen(q,d,D,45)&ok])
for n in ST:
    L=lin(Image.open(f'g-{n}.png').convert('RGB').resize((W//3,Hh//3),Image.LANCZOS)); g=lambda P:np.array([L[int(y/3),int(x/3)] for x,y in P if 0<x<W-3 and 0<y<Hh-3])
    a,b=g(U),g(Wd); print(n,'piste/woods median %.1f to 1; dimmest fifth of piste over median woods %.1f'%((np.median(a)+.05)/(np.median(b)+.05),(np.percentile(a,20)+.05)/(np.median(b)+.05)))
