from style import *
FONT=__import__('pathlib').Path(__file__).parents[2]/'native/App/Resources/Fonts/chivo-latin.ttf'
def font(n,w=800): f=ImageFont.truetype(str(FONT),n); f.set_variation_by_axes([w]); return f
name=sys.argv[1]; track=len(sys.argv)>2; st=ST[name]; D=np.load('D.npy'); im=Image.open(f'g-{name}.png').convert('RGB')
RED={'gouache':(150,22,38),'golden':(120,24,60),'poster':(196,62,38),'frost':(178,34,52)}[name]
INK={'easy':(16,110,58),'intermediate':(20,82,170),'advanced':(22,22,30)}
used=np.zeros((Hh//8,W//8),bool)
def free(b,claim):
    x0,y0,x1,y1=[int(v)//8 for v in b]
    if x0<1 or y0<1 or x1>=W//8-1 or y1>=Hh//8-1 or used[y0:y1+1,x0:x1+1].any(): return False
    if claim: used[y0:y1+1,x0:x1+1]=True
    return True
def parts(p,up,tol,least=4):
    q,d=scr(p,V,AZ); q[:,1]-=up*V[0]/(1+np.maximum(d,0)/V[4])*V[3]; ok=seen(q,d,D,tol); out=[];c=[]
    for a,k in zip(q,ok):
        if k: c.append(a)
        else:
            if len(c)>=least: out.append(np.array(c))
            c=[]
    if len(c)>=least: out.append(np.array(c))
    return out,q,ok
smooth=lambda q,k:np.c_[tuple(gaussian_filter(q[:,i],k,mode='nearest') for i in(0,1))]
def sign(d,x,y,k,n):
    for m,c in((n+4,'white'),(n,INK[k])):
        if k=='easy': d.ellipse((x-m,y-m,x+m,y+m),fill=c)
        elif k=='intermediate': d.rectangle((x-m*.88,y-m*.88,x+m*.88,y+m*.88),fill=c)
        else: d.polygon([(x,y-m*1.25),(x+m,y),(x,y+m*1.25),(x-m,y)],fill=c)
def words(q,t,ft,fill,plate=None,kind=None,places=(.5,.4,.6,.3,.7,.2,.8)):
    if q[-1,0]<q[0,0]: q=q[::-1]
    s=np.r_[0,np.cumsum(np.hypot(*np.diff(q,axis=0).T))]; n=ft.size; ws=[ft.getlength(c)+1.5 for c in t]; cs=list(t)
    if kind: ws=[n*1.25]+ws; cs=[None]+cs
    T=sum(ws)
    if s[-1]<T*1.06: return False
    for pl in places:
        a=s[-1]*pl-T/2
        if a<0 or a+T>s[-1]: continue
        m=np.cumsum([0]+ws[:-1])+np.array(ws)/2+a; P=np.c_[np.interp(m,s,q[:,0]),np.interp(m,s,q[:,1])]; e=n*.8; A=np.degrees(np.arctan2(np.interp(m+e,s,q[:,1])-np.interp(m-e,s,q[:,1]),np.interp(m+e,s,q[:,0])-np.interp(m-e,s,q[:,0])))
        if np.abs(np.diff(A)).max(initial=0)>20: continue
        h=n*.52
        if not all(free((x-h*.7,y-h*.7,x+h*.7,y+h*.7),False) for x,y in P): continue
        for x,y in P: free((x-h,y-h,x+h,y+h),True)
        d=ImageDraw.Draw(im)
        if plate:
            z=[tuple((np.interp(v,s,q[:,0]),np.interp(v,s,q[:,1]))) for v in np.linspace(max(0,a-12),min(s[-1],a+T+12),24)]
            for c,w in(('white',1.5),(plate,1.26)):
                d.line(z,fill=c,width=int(n*w),joint='curve')
                for e_ in(z[0],z[-1]): r=n*w/2; d.ellipse((e_[0]-r,e_[1]-r,e_[0]+r,e_[1]+r),fill=c)
        for ps in((0,1) if not plate else(1,)):
            for c,(x,y),an in zip(cs,P,A):
                if c is None:
                    if ps: sign(d,x,y,kind,n*.42)
                    continue
                g=Image.new('RGBA',(n*3,n*3)); ImageDraw.Draw(g).text((n*1.5,n*1.5),c,font=ft,fill='white' if ps==0 or plate else fill,anchor='mm',stroke_width=5 if ps==0 else 0,stroke_fill='white'); g=g.rotate(-an,Image.BICUBIC); im.paste(g,(int(x-n*1.5),int(y-n*1.5)),g)
        return True
    return False
def line(qs,layers,shade=70):
    m=Image.new('L',im.size,0); d=ImageDraw.Draw(m)
    for q in qs: d.line([(x+3,y+7) for x,y in q],fill=shade,width=layers[0][1],joint='curve')
    im.paste(tuple(int((v**(1/2.2))*255*.6) for v in hx(st['shadow'])),(0,0),m.filter(ImageFilter.GaussianBlur(4))); d=ImageDraw.Draw(im)
    for c,w in layers:
        for q in qs:
            d.line([tuple(a) for a in q],fill=c,width=w,joint='curve')
            for a in(q[0],q[-1]): d.ellipse((a[0]-w/2,a[1]-w/2,a[0]+w/2,a[1]+w/2),fill=c)
if track:
    r2=np.random.default_rng(3); T=[]
    N={}
    for f in F: N.setdefault(f['properties'].get('name'),[]).extend(raw(f))
    for n in ['Schwarzstrasse','Prosser','Martis','Iron Horse','Burnout','Challenger','Powder Bowl',"Logger's Loop",'Village Run']:
        for l in N[n]:
            t=along(l,8); t=t+np.c_[tuple(np.convolve(r2.normal(0,11,len(t)+16),np.ones(17)/17,'valid') for _ in(0,1))]; T+=[smooth(q,2) for q in parts(t,2,45,3)[0]]
    c={'gouache':((236,78,22),(255,150,64)),'golden':((214,30,72),(255,110,120)),'poster':((236,84,36),(255,156,84)),'frost':((232,72,36),(255,146,92))}[name]; line(T,[((255,255,255),21),(c[0],14),(c[1],5)],120)
lift=[]; hid=[]
for f in F:
    p=f['properties']
    if p['layer']!='lifts': continue
    l=raw(f)[0]; t=along(l,12)
    if len(t)<12: continue
    qs,q,ok=parts(t,11,12); qs=[np.c_[z[:,0],z[:,1]] for z in (smooth(z,min(12,len(z)/8)) for z in qs)]; lift.append((p.get('name'),qs)); hid.append((p.get('name'),round(1-ok.mean(),2)))
    if not qs: continue
    d=ImageDraw.Draw(im)
    g,_=scr(t[::9],V,AZ)
    for a,b,k in zip(g,q[::9],ok[::9]):
        if k: d.line([tuple(a),tuple(b)],fill=tuple(int(v*.55) for v in RED),width=4)
    line(qs,[((255,255,255),11),(RED,6)],60); d=ImageDraw.Draw(im)
    for e,k in((q[0],ok[0]),(q[-1],ok[-1])):
        if k: d.rounded_rectangle((e[0]-14,e[1]-11,e[0]+14,e[1]+11),5,fill=RED,outline='white',width=3)
print(name,'hidden share of lifts',[h for h in hid if h[1]>0])
for n,qs in sorted(lift,key=lambda x:-max((len(q) for q in x[1]),default=0)):
    if n and qs: words(max(qs,key=len),n.replace(' Express','').replace(' Gondola','').upper(),font(25,850),None,plate=RED)
best={}
for f in F:
    p=f['properties']
    if p['layer']=='lifts' or not p.get('name'): continue
    for l in raw(f):
        for z in parts(along(l,12),2,45)[0]: z=smooth(z,3); best.setdefault(p['name'],[]).append((np.hypot(*np.diff(z,axis=0).T).sum(),z,p.get('difficulty')))
for n,c in sorted(best.items(),key=lambda kv:-max(x[0] for x in kv[1])):
    _,z,k=max(c,key=lambda x:x[0]); k='advanced' if k in('expert','advanced') else k if k in INK else 'intermediate'
    for sz in(29,25,22):
        if words(z,n,font(sz,820),INK[k],kind=k): break
q,_=scr(SUM[None],V,AZ); a,b=q[0]; d=ImageDraw.Draw(im); ink=tuple(int(st['ink'][i:i+2],16) for i in(1,3,5))
d.text((a,b-92),'Mt. Pluto',font=font(54,800),fill=ink,anchor='mm',stroke_width=6,stroke_fill='white'); d.text((a,b-46),'8,610 ft',font=font(29,650),fill=ink,anchor='mm',stroke_width=5,stroke_fill='white')
im.save(f'm-{name}.png'); im.resize((1800,1125),Image.LANCZOS).save(f'm-{name}-s.jpg',quality=92)
