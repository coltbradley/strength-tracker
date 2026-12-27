from paint import *
from scipy.ndimage import label
F=json.load(open(S+'resort/ns.geojson'))['features']
SUM=np.array(world(-120.1403,39.2412))
def raw(f):
    g=f['geometry']; return [np.c_[world(*np.array(l)[:,:2].T)] for l in ([g['coordinates']] if g['type']=='LineString' else g['coordinates'])]
def along(p,step):
    s=np.r_[0,np.cumsum(np.hypot(*np.diff(p,axis=0).T))]; t=np.linspace(0,s[-1],max(2,int(s[-1]/step)+1)); return np.c_[np.interp(t,s,p[:,0]),np.interp(t,s,p[:,1])]
# view coords: u to the right of the picture, d away from the viewer; turned round the resort's middle
MX,MY=map(float,world(-120.128,39.258)); 
@njit
def xy(u,d,a):
    c=math.cos(a); s=math.sin(a); X=-u; Y=-(d-3000.)
    return MX+X*c-Y*s, MY+X*s+Y*c
def ud(p,a):
    X=p[:,0]-MX;Y=p[:,1]-MY;c,s=math.cos(a),math.sin(a); return np.c_[-(X*c+Y*s), 3000.-(-X*s+Y*c)]
# V: px, tilt, fold, bz, narrow, base, W, H, u0
@njit
def pj(u,d,z,V):
    s=V[0]/(1+max(d,0.)/V[4]); up=V[1]*V[2]*(1-math.exp(-d/V[2])) if d>0 else V[1]*d
    fade=.5+.5/(1+(max(d-7000,0.)/9000))
    return V[6]/2+(u-V[8])*s, V[5]-V[0]*up-V[3]*(z-1900.)*s*fade
@njit(parallel=True)
def depth(V,a,near=3.):
    W,H=int(V[6]),int(V[7]); o=np.full((H,W),np.float32(1e9))
    for c in prange(W):
        top=H; d=-1800.
        while d<60000 and top>0:
            s=V[0]/(1+max(d,0.)/V[4]); u=(c-W/2)/s+V[8]; x,y=xy(u,d,a); r=int(math.ceil(pj(u,d,height(x,y),V)[1]))
            if r<top:
                for k in range(max(r,0),top): o[k,c]=d
                top=max(r,0)
            d+= near if d<9000 else 25.
    return o
def scr(p,V,a,up=0):
    q=ud(p,a); return np.array([pj(q[i,0],q[i,1],height(p[i,0],p[i,1])+up,V) for i in range(len(p))]),q[:,1]
def seen(q,d,D,tol):
    r=q.round().astype(int); H,W=D.shape; ok=(r[:,0]>=0)&(r[:,0]<W)&(r[:,1]>=0)&(r[:,1]<H); o=np.zeros(len(q),bool); o[ok]=D[r[ok,1],r[ok,0]]>=d[ok]-tol; return o
if __name__=='__main__':
    L=[along(l,40) for f in F for l in raw(f)]; P=np.concatenate(L); up=np.concatenate([np.full(len(along(l,40)),11. if f['properties']['layer']=='lifts' else 2.) for f in F for l in raw(f)])
    best=[]
    for deg in range(-50,51,10):
        for tilt in(.4,.5,.6):
            a=math.radians(deg); V=np.array([.3,tilt,6200.,1.9,17000.,850.,1700.,950.,0.]); D=depth(V,a,8.)
            q,d=scr(P,V,a); q[:,1]-=up*V[0]*V[3]; best.append((round(seen(q,d,D,60).mean(),3),deg,tilt))
    print(sorted(best)[::-1][:12]); print([b for b in best if b[1]==0])
