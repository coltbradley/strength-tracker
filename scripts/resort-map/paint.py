"""Heights for the painted resort map. A working draft: RESORT_DATA holds the terrain tiles
(skiwork/tahoe/terrain.pmtiles), the lifts and runs (resort/ns.geojson, from map-pack/ski.py) and go-pmtiles."""
import json,math,subprocess,io,sys,os,numpy as np
from numba import njit,prange
from PIL import Image,ImageDraw,ImageFont,ImageFilter
from scipy.ndimage import gaussian_filter,map_coordinates,distance_transform_edt
S=os.environ['RESORT_DATA']+'/'
LAT0=39.262; K=math.cos(math.radians(LAT0)); CX=-120.137
def world(lon,lat): return (np.asarray(lon)-CX)*111320*K,(np.asarray(lat)-LAT0)*110950
# ---- heights
def merc(lon,la): return (lon+180)/360,(1-math.asinh(math.tan(math.radians(la)))/math.pi)/2
def dem(b,z,step):
    f=f'{S}paint/dem{z}_{step}.npy'
    if os.path.exists(f): return np.load(f)
    N=2**z; x0,y0=merc(b[0],b[3]); x1,y1=merc(b[2],b[1]); tx=range(int(x0*N),int(x1*N)+1); ty=range(int(y0*N),int(y1*N)+1); D=np.full((len(ty)*512,len(tx)*512),np.nan,np.float32)
    for j,yy in enumerate(ty):
        for i,xx in enumerate(tx):
            r=subprocess.run([S+'tools/bin/go-pmtiles','tile',S+'skiwork/tahoe/terrain.pmtiles',str(z),str(xx),str(yy)],capture_output=True).stdout
            if r:
                a=np.asarray(Image.open(io.BytesIO(r)).convert('RGB')).astype(float); D[j*512:(j+1)*512,i*512:(i+1)*512]=a[...,0]*256+a[...,1]+a[...,2]/256-32768
    X0,Y0=world(b[0],b[1]); X1,Y1=world(b[2],b[3]); xs=np.arange(X0,X1,step); ys=np.arange(Y0,Y1,step)
    lon=xs/(111320*K)+CX; lat=ys/110950+LAT0; mx=((lon+180)/360*N-tx[0])*512-.5; my=(((1-np.arcsinh(np.tan(np.radians(lat)))/np.pi)/2)*N-ty[0])*512-.5
    D[np.isnan(D)]=1897
    H=map_coordinates(D,np.meshgrid(my,mx,indexing='ij'),order=1,mode='nearest').astype(np.float32); np.save(f,H); return H
NB=(-120.215,39.215,-120.06,39.305); FB=(-120.415,38.70,-119.845,39.30)
SN,SF=5.,30.
HN=gaussian_filter(dem(NB,13,SN),1.2); HF=dem(FB,11,SF); NO=world(NB[0],NB[1]); FO=world(FB[0],FB[1])
@njit
def bil(H,x,y):
    h,w=H.shape
    if x<0:x=0.
    if y<0:y=0.
    if x>w-1.001:x=w-1.001
    if y>h-1.001:y=h-1.001
    i=int(x);j=int(y);u=x-i;v=y-j
    return (H[j,i]*(1-u)+H[j,i+1]*u)*(1-v)+(H[j+1,i]*(1-u)+H[j+1,i+1]*u)*v
nox,noy=map(float,NO); fox,foy=map(float,FO)
@njit
def height(x,y):
    i=(x-nox)/SN; j=(y-noy)/SN; a=min(i,j,HN.shape[1]-1-i,HN.shape[0]-1-j)*SN/600
    f=bil(HF,(x-fox)/SF,(y-foy)/SF)
    if a<=0: return f
    a=min(a,1.); return bil(HN,i,j)*a+f*(1-a)
