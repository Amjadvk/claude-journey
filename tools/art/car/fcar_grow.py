# What grows on the old car: moss in cushions with small shoots, creepers with folded leaves, weeds in the gaps, loose leaves. Everything stands on the car's own surface (the charts).
# python3 fcar_grow.py -> bake/growth.mesh (for the paint: what lies under it is darker) and journey/Art/fcar_growth.bin (for the app; its layout is told in FieldCarGrowth.swift)
from fcar_charts import *
import cv2
rng=np.random.default_rng(1978)
def lin(*c): c=np.array(c,'f4')/255; return np.where(c<.04045,c/12.92,((c+.055)/1.055)**2.4).astype('f4')
def unit(v): return v/np.maximum(np.linalg.norm(v,axis=-1,keepdims=True),1e-9)
def nz(p,f,seed=1,oct=3): p=np.asarray(p,'f4').reshape(-1,3); q=np.concatenate([p,np.zeros((len(p),1),'f4')],1).astype('f4').copy(); return fbm(q,f,oct,seed=seed)
V=[];I=[];count=0          # rows: x y z sway, nx ny nz phase, r g b occlusion, kind
MOSS,SHOOT,STEM,LEAF,LOOSE=range(5)
def add(p,n,c,tri,kind,sway=0,phase=0,ao=1):
    global count
    m=len(p); r=np.zeros((m,13),'f4'); r[:,0:3]=p; r[:,3]=sway; r[:,4:7]=unit(n); r[:,7]=phase; r[:,8:11]=c; r[:,11]=ao; r[:,12]=kind; V.append(r); I.append(np.asarray(tri,'u4').reshape(-1,3)+count); count+=m
def normals(p,tri):
    n=np.zeros_like(p); f=np.cross(p[tri[:,1]]-p[tri[:,0]],p[tri[:,2]]-p[tri[:,0]])
    for k in range(3): np.add.at(n,tri[:,k],f)
    return unit(n)
class Face:      # a chart as ground to stand on: gaps bridged, small steps smoothed
    def __init__(s,name,v,i):
        c=s.c=[q for q in CH if q['name']==name][0]; tri=i.reshape(-1,3); part=v[tri[:,0],7]; mat=v[tri[:,0],3]
        keep=(part==4) if name=='wing' else (part!=4)&(part!=5)&(part!=7)
        P,N,Z=flat(c,v,tri[keep].ravel().copy(),2); s.t=c['t']*2; seen=P[...,3]>0; s.seen=seen; zz=np.where(seen,Z,-9).astype('f4')
        k=cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(11,11)); zz=cv2.morphologyEx(zz,cv2.MORPH_CLOSE,k); w=(zz>-5).astype('f4'); b=lambda x,q:cv2.GaussianBlur(x,(0,0),q)
        s.z=np.where(w>0,b(np.where(w>0,zz,0),1.5)/np.maximum(b(w,1.5),1e-3),-9); n=np.where(seen[...,None],N[...,:3],0); s.n=unit(cv2.GaussianBlur(n,(0,0),4)); s.m=np.where(seen,N[...,3].astype(int)%16,-1); s.ok=s.z>-5; _,lab=cv2.distanceTransformWithLabels((~s.ok).astype('u1'),cv2.DIST_L2,5,labelType=cv2.DIST_LABEL_PIXEL); at=np.zeros(lab.max()+1,int); at[lab[s.ok]]=np.flatnonzero(s.ok); near=at[lab]; s.z=s.z.reshape(-1)[near]; s.n=s.n.reshape(-1,3)[near]
        s.aa=c['a']/(c['a']**2).sum(); s.dd=c['d']/(c['d']**2).sum(); s.ee=c['e']/(c['e']**2).sum()
    def at(s,p):       # from the car's space to the chart's own metres
        p=np.asarray(p,'f4'); return (p*s.c['a']).sum(-1),(p*s.c['d']).sum(-1)
    def ix(s,a,d): x=np.clip((np.asarray(a)-s.c['a0'])/s.t,0,s.z.shape[1]-1).astype(int); y=np.clip((np.asarray(d)-s.c['d0'])/s.t,0,s.z.shape[0]-1).astype(int); return y,x
    def point(s,a,d,up=0):
        q=s.ix(a,d); a=np.asarray(a,'f4')[...,None]; d=np.asarray(d,'f4')[...,None]; n=s.n[q]; p=a*s.aa+d*s.dd+s.z[q][...,None]*s.ee; return p+n*np.asarray(up,'f4')[...,None] if np.ndim(up) else p+n*up,n
v,i=mesh(); top,left,wing,front=(Face(n,v,i) for n in('top','left','wing','front'))
def nearSeat(p,grow=0): return ((p[0]+1.42)/(.30+grow))**2+((p[2]-.47)/(.36+grow))**2<1 and p[1]<.95

# ---- moss
def mossTone(p,lift):
    """two greens, a yellower one where the light comes and a cooler one, and brown where it died back; lift 0…1: from the ground to the tips"""
    a=np.clip(.5+2.2*(nz(p,26,71)-.5)+1.0*(nz(p,140,72)-.5),0,1)[:,None]; cool=np.clip((nz(p,7,75)-.44)*7,0,1)[:,None]; dead=np.clip((nz(p,11,73)-.58)*7,0,1)[:,None]*np.clip((nz(p,60,76)-.40)*4,0,1)[:,None]
    y=lin(62,64,26)+(lin(126,122,48)-lin(62,64,26))*a; g=lin(46,60,28)+(lin(92,112,52)-lin(46,60,28))*a; c=y+(g-y)*cool; c=c+(lin(112,86,48)*(.7+.6*a)-c)*dead*.85
    return c*(.62+.50*np.clip(lift,0,1.2)[:,None])
mr=np.random.default_rng(2077)      # the moss draws from its own numbers: whatever is changed in it, ivy and leaves stay where they are
def moss(f,a,d,ra,rb,ang,h,seed,shoots=1.0):
    wide=np.sqrt(ra*rb)
    if wide<=.024: return patch(f,a,d,ra,rb,ang,h,seed,shoots)
    ca,sa=np.cos(ang),np.sin(ang)                                                   # a wide one is many small ones that run into each other
    for k in range(int(np.clip(1.7*(wide/.0165)**2,4,15))):
        t=mr.random()*2*np.pi; r=.92*np.sqrt(mr.random()); x=r*ra*np.cos(t); y=r*rb*np.sin(t); b=mr.uniform(.012,.021)*(1.15-.45*r); patch(f,a+x*ca-y*sa,d+x*sa+y*ca,b*mr.uniform(1.0,1.7),b,ang+mr.normal()*.5,b*.6,seed+k*17,shoots)
def patch(f,a,d,ra,rb,ang,h,seed,shoots):
    rng=mr
    """a thin carpet with a ragged edge: a low skin, and short soft fur all over it and a little beyond; now and then a real cushion"""
    p0,n0=f.point(a,d)
    if not f.ok[f.ix(a,d)] or nearSeat(p0,.03): return
    thick=rng.random()<.10; h=min(h*(.60 if thick else .30),.015 if thick else .0062)+.0012; ca,sa=np.cos(ang),np.sin(ang); wide=np.sqrt(ra*rb)
    def edge(th): c=np.stack([np.cos(th),np.sin(th),th*0+seed*3.1],-1); return np.clip(1+.95*(nz(c*1.2,1,seed)-.5)+.30*(nz(c*3.0,1,seed+1,2)-.5),.5,1.5)
    def skin(x,y):      # x, y in the cushion's own circle; -> where it stands, how high, which way it faces
        aa=a+x*ra*ca-y*rb*sa; dd=d+x*ra*sa+y*rb*ca; p,n=f.point(aa,dd); r=np.hypot(x,y)/edge(np.arctan2(y,x))/1.12; r=np.clip(1-(1-r**2.2+1.5*(nz(p,34,seed+5,2)-.5)+.8*(nz(p,105,seed+6,2)-.5)),0,3); H=h*np.clip(1-r,0,1)**.7*np.clip(.55+.9*nz(p,60,seed+7,2),.4,1.4); return p,n,H,r,f.ok[f.ix(aa,dd)]      # (its edge is where this sinks under the paint: ragged like torn felt, never a star)
    seg=int(np.clip(2*np.pi*wide/.0100,8,26)); nr=int(np.clip(min(ra,rb)/.0068,2,5)); x=[np.zeros(1)]; y=[np.zeros(1)]
    for k in range(1,nr+1):
        th=(np.arange(seg)+(rng.random(seg)-.5)*.7*(k<nr))/seg*2*np.pi; r=np.clip(k/nr+(rng.random(seg)-.5)*.6/nr*(k<nr),0,1)*edge(th); x.append(r*np.cos(th)); y.append(r*np.sin(th))
    p,n,H,r,_=skin(np.concatenate(x),np.concatenate(y)); H=np.where(r>.97,-.0010-.0020*np.clip(r-1,0,1),H); e=unit(n*.7+np.array([0,1,0],'f4')*.4); q=(p+e*H[:,None]).astype('f4'); T=[(0,1+(k+1)%seg,1+k) for k in range(seg)]
    for j in range(nr-1):
        o,u=1+j*seg,1+(j+1)*seg
        for k in range(seg): k2=(k+1)%seg; T+=[(o+k,o+k2,u+k),(o+k2,u+k2,u+k)]
    T=np.array(T); T=T[(r[T]<.97).any(1)]                                            # (what lies wholly under the paint is not kept)
    if len(T)<3: return
    N=normals(q,T)
    if (N*n0).sum()<0: N=-N; T=T[:,::-1]
    used=np.unique(T); back=np.zeros(len(q),int); back[used]=np.arange(len(used)); T=back[T]; q,N,n,H=q[used],N[used],n[used],H[used]
    add(q,unit(N*.22+n+np.array([0,.22,0])),mossTone(q,.35+.45*H/h),T,MOSS,ao=np.clip(.62+.34*H/h,.5,1))
    m=int(min(150,shoots*np.pi*ra*rb/2.1e-5))
    if m<3: return
    th=rng.random(m)*2*np.pi; rr=np.sqrt(rng.random(m))*(1.12+.10*rng.random(m)**3)*edge(th); p,n,H,r,ok=skin(rr*np.cos(th),rr*np.sin(th)); s=rng.random((m,3))-.5; e=unit(n*.8+np.array([0,.45,0])+s*1.5); L=(rng.uniform(.0022,.0058,m)*(1.25 if thick else 1)*np.clip(1.25-.45*r,.45,1.2)*np.where(rng.random(m)<.03,1.9,1))[:,None]
    w=unit(np.cross(e,rng.random((m,3))-.5))*(.0014+.0009*rng.random((m,1))); q=p+e*(H*.85)[:,None]; keep=ok&(r<1.02+.16*rng.random(m)**2); c=mossTone(p,np.full(m,.62))*rng.uniform(.8,1.2,(m,1))
    P=np.stack([q-w-e*.0012,q+w-e*.0012,q+e*L],1)[keep].reshape(-1,3); k=int(keep.sum()); c=np.repeat(c[keep],3,0); c[2::3]*=1.38; add(P,np.repeat(unit(n[keep]*.9+e[keep]*.35),3,0),c,np.arange(k*3).reshape(-1,3),SHOOT,ao=np.tile([.68,.68,1],k))
def along(f,line,n,size,flat_=.45,spread=.012,seed=0,skip=.0,shoots=1.0,turn=None):
    rng=mr; n=int(n*1.45); size=(size[0]*.86,size[1]*.86)
    line=np.array(line,'f4'); s=np.r_[0,np.cumsum(np.linalg.norm(np.diff(line,axis=0),axis=1))]
    for k in range(n):
        u=(k+rng.uniform(.1,.9))/n*s[-1]; a=np.interp(u,s,line[:,0]); d=np.interp(u,s,line[:,1])
        if rng.random()<skip: continue
        t=np.array([np.interp(u+.01,s,line[:,0])-np.interp(u-.01,s,line[:,0]),np.interp(u+.01,s,line[:,1])-np.interp(u-.01,s,line[:,1])]); ang=np.arctan2(t[1],t[0]) if turn is None else turn
        b=rng.uniform(*size)*(.65+.9*rng.random()**2); moss(f,a+rng.normal()*spread*.5,d+rng.normal()*spread*.5,b*rng.uniform(1.5,2.7),b*rng.uniform(.75,1.05),ang+rng.normal()*.25,b*flat_*rng.uniform(.7,1.2)+.003,seed+k*13,shoots)
S=lambda z:-.968+.118*z*z
along(top,[(S(z),z) for z in np.linspace(-.74,-.10,12)],17,(.016,.038),.62,.016,100)          # the foot of the windscreen, more of it on the shaded side
along(top,[(S(z),z) for z in np.linspace(-.06,.74,12)],15,(.010,.026),.55,.014,400)
for (a,d,r) in [(-.99,-.64,.055),(-.985,-.50,.045),(-1.00,-.36,.040),(-.945,.66,.036),(-.98,.30,.026)]: moss(top,a,d,r*1.3,r*.75,1.5,r*.62,int(-a*999-d*77),1.2)
along(top,[(-1.145,-.51),(-1.106,-.765),(-1.015,-.757),(-1.05,-.50),(-1.145,-.51)],13,(.012,.030),.55,.012,700); along(top,[(-1.06,.50),(-1.02,.757),(-1.10,.768)],8,(.010,.024),.55,.010,900); along(top,[(-1.142,.70),(-1.14,.62)],2,(.010,.018),.5,.006,950)
along(top,[(-1.955,-.36),(-1.60,-.425),(-1.35,-.44),(-1.09,-.448)],10,(.007,.020),.5,.005,1000,.15); along(top,[(-1.955,-.36),(-1.955,.36)],7,(.006,.017),.5,.004,1200,.2); along(top,[(-1.95,.385),(-1.80,.402)],3,(.007,.014),.5,.004,1300); along(top,[(-1.085,-.44),(-1.085,.10)],5,(.006,.013),.5,.004,1350,.2)
for x in(-1.848,-1.765,-1.680): along(top,[(x,-.20),(x,.21)],3,(.007,.018),.6,.005,1400+int(x*-1000),.25)
along(top,[(-2.105,-.70),(-1.918,-.72),(-1.928,-.46)],4,(.006,.013),.5,.004,1600); along(top,[(-1.92,.46),(-1.915,.72),(-2.10,.70)],4,(.006,.012),.5,.004,1700)
along(top,[(-2.215,-.55),(-2.23,0),(-2.215,.5)],7,(.006,.015),.45,.006,1800,.2)
along(top,[(-.28,-.50),(0,-.505),(.4,-.50),(.72,-.485)],16,(.014,.036),.60,.016,2000,.08); along(top,[(-.26,.495),(.1,.500),(.45,.495),(.74,.475)],15,(.010,.028),.55,.014,2300,.1)          # the roof's two edges
for (a,d,r) in [(.30,.485,.045),(.52,.47,.050),(.63,.455,.038),(.05,-.49,.055),(.22,-.50,.050),(-.18,-.49,.040),(.60,-.47,.045)]: moss(top,a,d,r*1.5,r*.7,0,r*.55,int(a*991+d*37)+5000,1.2)
along(top,[(.80,-.45),(1.24,-.48),(1.62,-.53),(1.70,-.44)],9,(.010,.026),.5,.012,2600,.1); along(top,[(.80,.45),(1.24,.48),(1.62,.53),(1.70,.44),(1.70,-.1)],11,(.010,.024),.5,.012,2700,.1); along(top,[(.80,-.4),(.80,.4)],6,(.008,.018),.5,.008,2800,.1)
belt=lambda x:np.interp(x,[-2.24,-2.10,-1.95,-1.70,-.85,.25,1.0,2.05],[.468,.492,.505,.515,.541,.578,.595,.612])
along(left,[(x,-(belt(x)+.017)) for x in np.linspace(-.93,.94,14)],30,(.006,.016),.55,.004,3000,.22); along(left,[(x,-(belt(x)-.021)) for x in np.linspace(-.9,.9,14)],9,(.006,.013),.4,.004,3300,.2,.7); along(left,[(x,-(belt(x)+.012)) for x in np.linspace(-2.05,-1.72,5)],5,(.006,.012),.5,.004,3400,.2)
along(left,[(-.72,-.788),(-.41,-.798),(.285,-.807),(.50,-.816)],15,(.009,.020),.60,.005,3500,.18); along(left,[(.50,-.818),(.64,-.862),(.77,-.910)],6,(.014,.030),.60,.007,3700)          # the window sills
for (a,d,r) in [(-.34,-.806,.036),(-.44,-.803,.026),(-.02,-.812,.040),(.10,-.813,.030),(.66,-.872,.044),(.58,-.842,.036)]: moss(left,a,d,r*1.75,r*.66,0,r*.50,int(a*877)+6000,1.2)
along(left,[(.95,-.905),(1.36,-.893),(1.70,-.878)],8,(.007,.016),.5,.004,3900,.1); along(left,[(-.866,-.53),(-.85,-.32)],3,(.006,.012),.45,.003,4000); along(left,[(.235,-.60),(.21,-.40)],3,(.006,.010),.4,.003,4050)
wa=lambda x,y:x+.7*y
along(wing,[(wa(1.985,1.188),z) for z in np.linspace(-.72,.70,8)],14,(.008,.024),.5,.012,4200,.1); along(wing,[(wa(2.27,1.243),z) for z in np.linspace(-.7,.6,6)],6,(.008,.018),.5,.008,4400,.2)
for (x,y,z,r) in [(2.03,1.20,.62,.045),(2.06,1.20,.30,.050),(2.10,1.205,.18,.036),(2.0,1.19,-.55,.040),(2.08,1.205,-.12,.026)]: moss(wing,wa(x,y),z,r*.8,r*1.5,0,r*.5,int(z*999)+7000,1.2)
nm=sum(len(t) for t in I); print('moss',nm,'triangles')

# ---- leaves: two folded halves, broad and soft, the tip hanging
GREEN=[lin(48,74,38),lin(58,86,42),lin(70,98,50),lin(42,66,38),lin(82,108,56)]; YOUNG=[lin(106,130,66),lin(92,120,58)]
def leaf(at,dir_,nor,size,col,kind=LEAF,sway=.5,phase=0,fold=.35,droop=.25,lobes=0.,ao=1.):
    d=unit(dir_-nor*(dir_*nor).sum()); s=np.cross(nor,d); shape=[(0,.02),(.30,.03),(.47,.26),(.40,.56 if lobes else .60),(.20,.84),(0,1.06)]
    if lobes: shape=[(0,.05),(.30,-.04),(.50,.24),(.33,.44),(.36,.66),(0,1.05)]
    mid=[(0,.05),(0,.40),(0,.74),(0,1.06)]; P=[]; 
    def put(x,y): return at+(d*y+s*x*np.cos(fold)+nor*(abs(x)*np.sin(fold)-droop*y*y*.6))*size
    pts=[put(*m) for m in mid[:3]]+[put(*shape[-1])]; R=[put(x,y) for x,y in shape[1:-1]]; Lf=[put(-x,y) for x,y in shape[1:-1]]
    T=[(0,4,5),(0,5,1),(1,5,6),(1,6,2),(2,6,7),(2,7,3),(0,9,8),(0,1,9),(1,10,9),(1,2,10),(2,11,10),(2,3,11)]; p=np.array(pts+R+Lf,'f4'); T=np.array(T)
    n=normals(p,T); n=np.where((n*nor).sum(-1,keepdims=True)<0,-n,n); c=np.tile(col,(12,1))*(rng.uniform(.88,1.12,(12,1))); c[:4]=c[:4]*1.16+.004; y=((p-at)*d).sum(-1)/size
    add(p,n,c,T,kind,sway=sway*np.clip(.25+.75*y,0,1),phase=phase,ao=ao)
def stem(p,r0,r1,col,sway=0,phase=0,seg=5):
    p=np.asarray(p,'f4'); m=len(p); t=unit(np.gradient(p,axis=0)); u=unit(np.cross(t,np.array([.3,.2,.9]))); w=np.cross(t,u); R=np.linspace(r0,r1,m)[:,None]*(.85+.3*nz(p,80,31)[:,None]); P=[];N=[]
    for k in range(seg): a=k/seg*2*np.pi; n=u*np.cos(a)+w*np.sin(a); P.append(p+n*R); N.append(n)
    P=np.stack(P,1).reshape(-1,3); N=np.stack(N,1).reshape(-1,3); T=[]
    for j in range(m-1):
        for k in range(seg): a,b=j*seg+k,j*seg+(k+1)%seg; T+=[(a,b,a+seg),(b,b+seg,a+seg)]
    c=np.repeat(col*(.7+.6*nz(p,60,32)[:,None]),seg,0); sw=np.repeat(np.broadcast_to(np.asarray(sway,'f4'),(m,)),seg); add(P,N,c,T,STEM,sway=sw,phase=phase)
WOOD=lin(96,70,46); GREENWOOD=lin(98,108,58)
def curve(q,step=.012):
    q=np.array(q,'f4'); e=np.concatenate([[2*q[0]-q[1]],q,[2*q[-1]-q[-2]]]); out=[]
    for k in range(1,len(e)-2):
        a,b,c,d=e[k-1],e[k],e[k+1],e[k+2]; n=max(2,int(np.linalg.norm(c-b)/step)); t=np.arange(n)[:,None]/n; out.append(.5*((2*b)+(c-a)*t+(2*a-5*b+4*c-d)*t*t+(3*b-3*c+d-a)*t**3))
    return np.concatenate(out+[q[-1:]])
def creeper(way,r0,r1,leaves,size,seed,free=False,branch=.0,sway0=.05,young=.15,wind=1.,lobes=.6,hang=0.,col=None,depth=0):
    """way: [(face, across, down)] or points in the car's space with face None; leaves: how many a metre"""
    P=[];L=[]
    for w in way:
        if w[0] is None: P.append(np.array(w[1:],'f4')); L.append(None)
        else: p,n=w[0].point(w[1],w[2]); P.append(p); L.append(w[0])
    c=curve(P); m=len(c); w=np.stack([nz(c,9,seed+1)-.5,nz(c,9,seed+2)-.5,nz(c,9,seed+3)-.5],-1)*.055*min(1,m/30); c=c+w; n=np.tile(np.array([0,1,0],'f4'),(m,1)); on=np.zeros(m,bool)
    if not free:
        for f in [q for q in (top,left,wing) if any(q is l for l in L)]:
            a,d=f.at(c); q=f.ix(a,d); ok=f.ok[q]; s,ns=f.point(a,d); near=ok&(np.linalg.norm(s-c,axis=-1)<.07)&((ns*unit(f.c['e'])).sum(-1)>.35)&~on; lift=(r0*.5+.007*np.clip(nz(c,14,seed+4)*2-.9,0,1))[near]; c[near]=s[near]+ns[near]*lift[:,None]; n[near]=ns[near]; on|=near
        k=np.ones(7)/7; pad=np.pad(c,((3,3),(0,0)),'edge'); sm=np.stack([np.convolve(pad[:,j],k,'valid') for j in range(3)],-1); c=np.where(on[:,None],.55*c+.45*sm,sm)
    c=c.astype('f4'); u=np.linspace(0,1,m); ph=rng.random(); sw=np.where(on,sway0*.3,sway0+.5*wind*(u if hang==0 else 1)); 
    stem(c[::2] if m>8 else c,r0,r1,col if col is not None else WOOD*(1-.0)+(GREENWOOD-WOOD)*min(1,max(0,(.004-r0)/.003)),sway=sw[::2] if m>8 else sw,phase=ph,seg=5 if r0>.003 else 3)
    t=unit(np.gradient(c,axis=0)); length=np.linalg.norm(np.diff(c,axis=0),axis=1).sum()
    for k in range(int(length*leaves*.80)):
        j=int(rng.integers(1,m)); 
        if nearSeat(c[j],.05): continue
        side=unit(np.cross(t[j],n[j]))*(1 if rng.random()<.5 else -1); d=unit(side*rng.uniform(.5,1.2)+t[j]*rng.uniform(-.2,.9)+n[j]*rng.uniform(.0,.7)+np.array([0,-1,0])*(.35+hang)*rng.random()*(1 if n[j][1]<.6 or hang else 0)); s=rng.uniform(*size)*1.32*(1-.30*u[j])*(.62+.60*rng.random()); b=c[j]+d*s*rng.uniform(.25,.7)+n[j]*rng.uniform(.002,.016)
        N=unit(n[j]*rng.uniform(.5,1.1)+np.array([0,1,0])*rng.uniform(.3,.9)+(rng.random(3)-.5)*.8); C_=YOUNG[rng.integers(2)] if rng.random()<young+.25*(u[j]>.85) else GREEN[rng.integers(5)]
        if rng.random()<.035: C_=lin(150,132,60) if rng.random()<.6 else lin(118,78,44)
        stem(np.stack([c[j],b]),.0011,.0008,GREENWOOD,sway=[sw[j],.45],phase=ph+j*.01,seg=3); leaf(b,d,N,s,C_*rng.uniform(.8,1.15),sway=.45+.55*rng.random(),phase=(ph+rng.random()*.3)%1,fold=rng.uniform(.15,.55),droop=rng.uniform(.1,.6),lobes=rng.random()<lobes,ao=rng.uniform(.7,1))
    if depth<1:
        for k in range(int(length*branch)):
            j=int(rng.integers(3,m-1)); f=next((q for q,o in ((left,abs(n[j][2])>.6),(top,True)) if o),top)
            if not on[j] or nearSeat(c[j],.06): continue
            a,d=f.at(c[j]); g=rng.uniform(0,2*np.pi); l=rng.uniform(.06,.20); q=[(f,a,d)]
            for e in (1,2,3): g+=rng.normal()*.5; a+=np.cos(g)*l/3; d+=np.sin(g)*l/3; q.append((f,a,d))
            if any(not f.ok[f.ix(x[1],x[2])] or nearSeat(f.point(x[1],x[2])[0],.05) for x in q): continue
            creeper(q,r1*1.1,.0010,leaves*1.25,(size[0]*.75,size[1]*.8),seed+50+k,young=young+.15,lobes=lobes,depth=1)
T_,L_,W_=top,left,wing
# from the ground before the front arch over the wing's ridge to the vent by the windscreen (it keeps clear of the seat)
creeper([(L_,-1.735,-.06),(L_,-1.725,-.22),(L_,-1.700,-.38),(L_,-1.665,-.50),(L_,-1.62,-.60),(T_,-1.56,.775),(T_,-1.40,.800),(T_,-1.25,.795),(T_,-1.155,.735),(T_,-1.13,.64)],.0095,.0034,62,(.028,.054),10,branch=6.5)
creeper([(L_,-1.76,-.05),(L_,-1.745,-.25),(L_,-1.69,-.44),(L_,-1.655,-.56),(T_,-1.60,.77)],.0055,.0020,60,(.024,.046),20,branch=5)
# behind the front arch, up the door's gap, the pillar beside the windscreen, along the roof's edge
creeper([(L_,-.900,-.05),(L_,-.895,-.25),(L_,-.872,-.42),(L_,-.868,-.58),(L_,-.850,-.70),(T_,-.83,.742),(T_,-.66,.672),(T_,-.48,.603),(T_,-.32,.543),(T_,-.12,.505),(T_,.12,.505),(T_,.36,.497),(T_,.58,.480)],.0065,.0022,52,(.024,.050),30,branch=5.0,young=.2)
creeper([(L_,-.93,-.04),(L_,-.905,-.22),(L_,-.89,-.36),(L_,-.862,-.50),(L_,-.835,-.62)],.0046,.0018,74,(.026,.052),40,branch=5)
creeper([(T_,-.60,.650),(T_,-.52,.560),(T_,-.47,.480),(T_,-.50,.400)],.0022,.0010,34,(.014,.028),50,branch=3,young=.4); creeper([(T_,-.40,.572),(T_,-.36,.50),(T_,-.38,.40),(T_,-.42,.34)],.0020,.0010,30,(.013,.026),60,branch=2,young=.4); creeper([(T_,-.78,.715),(T_,-.75,.64),(T_,-.79,.56)],.0020,.0010,30,(.014,.026),65,branch=2,young=.4)
# strands that hang from the roof over the side window
for k,(x,l) in enumerate([(-.10,.12),(.12,.17),(.27,.24),(.34,.15),(.55,.10)]): creeper([(T_,x,.500),(L_,x+.006,-1.050),(L_,x+.02,-1.050+l*.5),(L_,x+.012+.02*(k%2),-1.050+l)],.0018,.0009,58,(.018,.036),70+k*7,sway0=.12,young=.3,hang=.6)
# the roof's far edge, seen against the field
creeper([(T_,-.36,-.545),(T_,-.15,-.505),(T_,.10,-.502),(T_,.38,-.496),(T_,.62,-.485)],.0040,.0018,54,(.024,.048),110,branch=5,young=.3)
# from the tail up to the wing, and over it
creeper([(T_,1.70,.30),(None,1.80,1.00,.285),(None,1.90,1.10,.30),(None,1.950,1.165,.305),(W_,wa(1.985,1.190),.300),(W_,wa(2.08,1.205),.24),(W_,wa(2.15,1.22),.08),(W_,wa(2.10,1.21),-.10),(W_,wa(2.16,1.22),-.30)],.0050,.0018,80,(.024,.048),130,branch=3,young=.3,sway0=.08)
for k,(x,z,l) in enumerate([(1.955,.36,.16),(1.958,.27,.24),(1.955,.20,.15),(1.95,.32,.27),(1.952,.24,.19)]): creeper([(W_,wa(2.0,1.19),z),(None,1.945,1.170,z),(None,1.930,1.170-l*.5,z+.01),(None,1.925,1.170-l,z-.01)],.0020,.0009,120,(.022,.042),150+k*9,sway0=.15,young=.3,hang=.6)
# the back arch and the quarter window
creeper([(L_,.965,-.06),(L_,.958,-.24),(L_,.945,-.40),(L_,.925,-.55),(L_,.88,-.68),(L_,.82,-.80),(L_,.77,-.89)],.0042,.0016,34,(.022,.044),170,branch=3,young=.25)
# young shoots standing up: on the wing, on the roof's far edge, in the vents
def shoots(f,a,d,n,tall,size,seed):
    for k in range(n):
        p,nn=f.point(a+rng.normal()*.022,d+rng.normal()*.035)
        if nearSeat(p,.04): continue
        e=unit(np.array([rng.normal()*.35,1,rng.normal()*.35])); l=rng.uniform(*tall); b=np.array([rng.normal(),0,rng.normal()])*l*.25; q=np.stack([p+e*l*t+b*t*t for t in np.linspace(0,1,6)]); ph=rng.random(); stem(q,.0016,.0008,lin(104,124,60),sway=np.linspace(0,.8,6),phase=ph,seg=3)
        for j in range(int(l/.018)+2):
            t=min(1,.25+.75*j/(l/.018+1)); g=j*2.4+k; o=np.array([np.cos(g),.35+.5*t,np.sin(g)]); x=q[0]+e*l*t+b*t*t; leaf(x,unit(o),unit(np.array([-np.cos(g)*.5,1,-np.sin(g)*.5])),rng.uniform(*size)*(1.1-.5*t),(YOUNG if rng.random()<.6 else GREEN)[rng.integers(2)]*rng.uniform(.85,1.1),sway=.4+.6*t,phase=ph,fold=.3,droop=.3)
shoots(W_,wa(2.07,1.20),.27,11,(.07,.17),(.020,.036),1); shoots(W_,wa(2.04,1.20),.50,4,(.04,.09),(.018,.028),2); shoots(T_,.12,-.495,7,(.04,.10),(.020,.034),3); shoots(T_,-1.08,-.63,5,(.03,.07),(.016,.026),4); shoots(T_,.62,-.47,4,(.04,.08),(.018,.030),5)
# weeds in the gaps
for k,(a,d) in enumerate([(-1.955,-.30),(-1.945,.30),(-1.955,.02),(-1.68,-.10),(-1.765,.12),(-1.848,-.05),(-1.60,-.425),(-1.30,-.44),(-1.085,-.30),(-.96,-.20),(-.965,.12),(-1.05,.72),(-1.12,-.70),(1.70,.2),(.80,.1),(.80,-.3),(-2.225,-.2)]):
    p,n=T_.point(a,d)
    if nearSeat(p,.02): continue
    for j in range(rng.integers(4,8)): g=rng.random()*6.28; leaf(p-n*.002,unit(np.array([np.cos(g),rng.uniform(.4,1.4),np.sin(g)])),unit(np.array([-np.cos(g)*.6,1,-np.sin(g)*.6])),rng.uniform(.014,.032),GREEN[rng.integers(5)]*rng.uniform(.8,1.2),sway=.35,phase=rng.random(),fold=.4,droop=.35)
# loose leaves, most of them where the wind lays them down
DRY=[lin(134,96,52),lin(108,74,42),lin(158,134,64),lin(120,112,58),lin(92,62,38),lin(146,112,58)]
def loose(f,a,d):
    p,n=f.point(a,d,.0025)
    if not f.ok[f.ix(a,d)] or n[1]<.45 or nearSeat(p,.02): return
    g=rng.random()*6.28; leaf(p,unit(np.array([np.cos(g),0,np.sin(g)])),unit(n+(rng.random(3)-.5)*.35),rng.uniform(.026,.058),DRY[rng.integers(6)]*rng.uniform(.8,1.15),LOOSE,sway=0,fold=rng.uniform(.05,.45),droop=rng.uniform(-.25,.2),lobes=rng.random()<.4)
for k in range(12): z=rng.uniform(-.7,.7); loose(T_,S(z)+rng.uniform(-.09,.03),z)
for k in range(16): loose(T_,rng.uniform(-2.15,-1.10),rng.uniform(-.75,.75))
for k in range(9): loose(T_,rng.uniform(-.2,.75),rng.uniform(-.45,.45))
for k in range(8): loose(T_,rng.uniform(.82,1.85),rng.uniform(-.6,.6))
for k in range(4): loose(T_,rng.uniform(-.85,-.40),rng.uniform(-.4,.5))
for k in range(5): loose(W_,wa(rng.uniform(2.0,2.25),1.21),rng.uniform(-.6,.6))
R=np.concatenate(V); T=np.concatenate(I); R=R[:]; print(len(R),'corners',len(T),'triangles')
# for the paint: the same layout as the car's mesh
m=np.zeros((len(R),8),'f4'); m[:,:3]=R[:,:3]; m[:,3]=R[:,12]; m[:,4:7]=R[:,4:7]
open(BAKE+'/growth.mesh','wb').write(np.array([len(m),T.size],'u4').tobytes()+m.tobytes()+T.astype('u4').tobytes())
# for the app
lo,hi=R[:,:3].min(0)-.001,R[:,:3].max(0)+.001; q=np.zeros(len(R),dtype=[('p','<u2',3),('s','u1'),('f','u1'),('n','i1',2),('k','u1'),('a','u1'),('c','u1',4)]); q['p']=np.round((R[:,:3]-lo)/(hi-lo)*65535)
q['s']=np.clip(R[:,3],0,1)*255; q['f']=(R[:,7]%1)*255; n=R[:,4:7]; o=n[:,:2]/np.abs(n).sum(1,keepdims=True); f=n[:,2]<0; o[f]=(1-np.abs(o[f][:,::-1]))*np.where(o[f]>=0,1,-1); q['n']=np.round(o*127); q['k']=R[:,12]; q['a']=np.clip(R[:,11],0,1)*255
c=np.clip(R[:,8:11],0,1); c=np.where(c<.0031308,c*12.92,1.055*np.power(np.maximum(c,1e-6),1/2.4)-.055); q['c'][:,:3]=np.round(c*255)
b=b'FCG1'+np.array([len(R),T.size],'<u4').tobytes()+np.concatenate([lo,hi]).astype('<f4').tobytes()+q.tobytes()+T.astype('<u4').tobytes(); open(W+'/journey/Art/fcar_growth.bin','wb').write(b); print(len(b)//1024,'KB')
