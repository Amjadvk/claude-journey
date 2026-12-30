# The old car's age, layer upon layer as it happened (python3 fcar_bake.py [all|top,left,…]): white paint over grey primer, stripes on top of it, then sun, rubbing and stones,
# then water, rust, algae, mud. Everything is reckoned in the car's own space, so that charts agree where they meet, nothing tiles and left differs from right.
from fcar_save import *
import cv2, time
def lin(*c): c=np.array(c,'f4')/255; return np.where(c<.04045,c/12.92,((c+.055)/1.055)**2.4).astype('f4')
def code(c): c=np.clip(c,0,1); return np.where(c<.0031308,c*12.92,1.055*np.power(np.maximum(c,1e-6),1/2.4)-.055)
def ss(a,b,x): t=np.clip((x-a)/(b-a),0,1); return t*t*(3-2*t)
def mix(a,b,t): return a+(b-a)*(t[...,None] if np.ndim(t)==2 and (np.ndim(a)==3 or np.ndim(b)==3 or np.ndim(b)==1 and len(b)==3) else t)
def blur(x,s): return cv2.GaussianBlur(x,(0,0),s)
PAINT,RUBBER,GLASS,TYRE,RIM,DARK,AMBER,CLEAR,RED,STEEL,CLOTH,LAMP=range(12)
beltY=lambda x:np.interp(x,[-2.24,-2.10,-1.95,-1.70,-.85,.25,1.0,2.05],[.468,.492,.505,.515,.541,.578,.595,.612])
SEAT=(-1.42,.47)

# ---- where water comes from: (x, where across, how wide, how long, how strong), rust running from it
SIDE=[(-.545,.772,.070,.50,1.35),(-.60,.765,.040,.34,1.1),(-.50,.768,.03,.30,.9),(.045,.672,.030,.26,.75),(.185,.672,.020,.34,.8),(.262,.80,.018,.30,.8),(-.765,.795,.016,.24,.7),(-.862,.60,.014,.30,.7),(-.856,.44,.014,.20,.6),(.50,.815,.022,.26,.55),(.735,.885,.02,.30,.6),
      (-.40,.795,.012,.16,.5),(.02,.555,.02,.22,.6),(-.33,.530,.016,.26,.7),(.215,.56,.020,.28,.8),(.60,.57,.016,.25,.7),(.90,.575,.02,.24,.7),(.96,.895,.02,.24,.7),(1.33,.885,.014,.18,.5),(1.66,.87,.02,.26,.8),(-1.98,.395,.012,.12,.6),(-1.86,.49,.02,.16,.6),
      (1.80,.58,.03,.22,.7),(-1.63,.50,.012,.2,.6),(.79,.80,.03,.12,.5),(-1.30,.640,.05,.05,.4),(1.30,.66,.05,.05,.35)]
# from above: (x, z, which way along x, how wide, how long, how strong)
TOP=[(-1.004,-.045,-1,.030,.30,.9),(-1.085,-.43,-1,.020,.30,.8),(-1.085,.44,-1,.018,.16,.5),(-.955,-.66,-1,.03,.20,.8),(-1.10,-.64,-1,.05,.22,.7),(-1.13,.60,-1,.04,.08,.5),(-1.862,-.20,-1,.02,.22,.7),(-1.862,.17,-1,.016,.18,.6),(-1.60,-.24,-1,.02,.26,.5),
     (-1.955,-.33,-1,.02,.18,.6),(-1.955,.22,-1,.014,.20,.6),(-2.10,.50,-1,.03,.10,.6),(-2.10,-.62,-1,.03,.10,.7),(-.31,-.30,1,.016,.20,.45),(-.31,.12,1,.012,.14,.4),(.795,-.25,-1,.03,.12,.5),(1.69,-.30,1,.03,.25,.8),(1.69,.12,1,.03,.25,.7),(1.69,.38,1,.02,.25,.8)]

def runs(X,Y,src,P,seed):
    """rust carried down by water: narrow threads of different length, winding a little"""
    a=np.zeros(X.shape,'f4'); wob=(fbm(P,7,2,seed=seed)-.5)*.045; thread=np.zeros(X.shape,'f4')
    for k,(x0,y0,w,l,s) in enumerate(src):
        dy=y0-Y; box=(dy>-.012)&(dy<l*1.6)&(np.abs(X-x0)<w*3+.05)
        if not box.any(): continue
        d=dy[box]; dx=X[box]-x0-wob[box]*np.clip(d*6,0,1); q=np.stack([dx*np.where(w>.028,27,64)+k*17.3,d*(5.5 if w>.028 else 1.6)+k*3.1,np.full(d.shape,k*5.7,'f4'),d*0],-1).astype('f4')
        t=np.clip((fbm(q,1,3,seed=seed+k)-.28)*2.3,0,1); reach=l*(.25+1.05*t)*np.exp(-(dx/w)**2*.6)
        wide=np.exp(-(dx/(w*(1.25+.5*d/l)))**2)*ss(-.012,.004,d)*s; v=wide*np.maximum(np.clip(1-d/np.maximum(reach,1e-3),0,1)**.7*(.66+.30*t),.68*np.clip(1-d/(l*1.25),0,1)*(.82+.32*t)); a[box]=np.maximum(a[box],v)
    return a

def stripes(P,N,part):
    """0 none, 1 brick red, 2 dark blue, 3 light blue; our own arrangement. Second: how sharply inside (metres to the nearest edge)"""
    x,y,z=P[...,0],P[...,1],P[...,2]; s=np.zeros(x.shape,'u1'); e=np.full(x.shape,9,'f4')
    def band(m,v,a,b,c):
        k=m&(v>a)&(v<b); s[k]=c; e[m]=np.minimum(e[m],np.minimum(abs(v-a),abs(v-b))[m])
    wob=(fbm(P,3,2,seed=61)-.5)*.007+(fbm(P,90,2,seed=62)-.5)*.0035; grow=np.interp(x,[-2.3,-1.0,-.3,.8,2.0],[.93,1.04,.86,.84,.95]); q=z/grow+wob
    m=(np.abs(z)<.68)&(part!=4)&(N[...,1]>.25)&((y>.462)|(x>-2.0))&((np.abs(z)<.50)|(x<-.85)|(x>.8))
    for a,b,c in [(-.640,-.500,1),(-.500,-.360,2),(-.338,-.232,3),(.128,.242,3),(.242,.384,2),(.384,.532,1)]: band(m,q,a,b,c)
    # the sweep on the flanks: up from the sill, over the door, level over the rear arch
    left=z>0; x1=np.where(left,x,x+.22); f=np.interp(x1,[-.75,-.45,-.15,.15,.45,.75,1.05,1.4,2.1],[.02,.24,.455,.610,.712,.765,.792,.790,.755]); sl=np.gradient(np.interp(np.linspace(-1,2.2,641),[-.75,-.45,-.15,.15,.45,.75,1.05,1.4,2.1],[.02,.24,.455,.610,.712,.765,.792,.790,.755]),.005)
    sl=np.interp(x1,np.linspace(-1,2.2,641),sl); d=(y-f)/np.sqrt(1+sl*sl)+wob; w=np.interp(x1,[-.5,.2,1.0,2],[1.05,.95,.62,.55]); d=d/w
    m=(np.abs(z)>.64)&(part!=4)&(N[...,1]<.75)&(y<.80+.11*ss(.3,.9,x))&(x>-.82)&(y>.24)
    for a,b,c in [(.205,.415,3),(.005,.205,2),(-.205,.005,1)]: band(m,d,a,b,c)
    m=(part==4)&(y>1.10)
    for a,b,c in [(-.70,-.43,1),(-.43,-.31,2),(-.31,-.02,3),(.17,.40,1),(.40,.47,2),(.47,.66,3)]: band(m,z+wob*2,a,b,c)
    return s,e

def shadeOf(c,Z,seen):
    """what grows on the car keeps the light off it: how dark (0…1), and where moss stands"""
    v,i=mesh('growth'); tri=i.reshape(-1,3)
    if c['name'] in('wing','legL','legR'): p=v[tri[:,0],:3]; tri=tri[(p[:,1]>1.0)&(p[:,0]>1.6)]
    P,N,G=flat(c,v,tri.ravel().copy()); up=G-Z; on=(P[...,3]>0)&seen&(up>-.004)&(up<.12); kind=N[...,3].astype(int); on&=(up<.05)|(kind>1); px=c['t']; moss=(on&(kind<2)).astype('f4'); f=on.astype('f4')*np.where(kind<2,.45,1).astype('f4')
    near=np.clip(1-up/.05,.12,1); dark=np.clip(.55*blur(f*near,.004/px)+.42*blur(f*near,.014/px),0,.75); return dark,np.clip(blur(moss,.006/px)*1.1+.9*blur(moss,.018/px),0,1)
def bake(c,v,i):
    t0=time.time(); tri=i.reshape(-1,3); part=v[tri[:,0],7]; name=c['name']; wing=name in('wing','legL','legR')
    keep=(part==4) if wing else (part!=4)&(part!=5)&(part!=7)
    if name=='legL': keep&=v[tri[:,0],2]>.6
    if name=='legR': keep&=v[tri[:,0],2]<-.6
    P,N,Z=flat(c,v,tri[keep].ravel().copy()); seen=P[...,3]>0; code_=N[...,3].astype(int); M=np.where(seen,code_%16,DARK); part=code_//16; px=c['t']; h_,w_=Z.shape
    dark,mossy=shadeOf(c,Z,seen)
    # unseen places take the nearest seen point, so that no seam shows at a chart's edge
    if not seen.all():
        _,lab=cv2.distanceTransformWithLabels((~seen).astype('u1'),cv2.DIST_L2,5,labelType=cv2.DIST_LABEL_PIXEL); at=np.zeros(lab.max()+1,int); at[lab[seen]]=np.flatnonzero(seen); near=at[lab]
        P=P.reshape(-1,4)[near]; N=N.reshape(-1,4)[near]; M=M.reshape(-1)[near]; part=part.reshape(-1)[near]; Z=Z.reshape(-1)[near]
    N[...,:3]/=np.maximum(np.linalg.norm(N[...,:3],axis=-1,keepdims=True),1e-6); x,y,z=P[...,0],P[...,1],P[...,2]; up=N[...,1]; flat_=ss(.25,.8,up)
    # ---- gaps, seams, edges
    jump=np.zeros(Z.shape,bool)
    for ax in (0,1): g=np.abs(np.diff(Z,axis=ax))>.006; jump[1:]|=g if ax==0 else False; jump[:,1:]|=g if ax==1 else False
    gap=(M==DARK)|jump; dgap=cv2.distanceTransform((~gap).astype('u1'),cv2.DIST_L2,5)*px
    seam=(M!=PAINT)&(M!=DARK); dseam=cv2.distanceTransform((~seam).astype('u1'),cv2.DIST_L2,5)*px
    na=(N[...,:3]*c['a']/np.linalg.norm(c['a'])).sum(-1); nd=(N[...,:3]*c['d']).sum(-1)
    def curve(s): return (cv2.Sobel(blur(na,s),cv2.CV_32F,1,0,ksize=3)+cv2.Sobel(blur(nd,s),cv2.CV_32F,0,1,ksize=3))/8/px        # 1/metres: above 0 it bulges
    k1,k2=curve(.004/px),curve(.014/px); edge=ss(6,60,k1)+.8*ss(2,14,k2); hollow=ss(4,30,-k2)
    # ---- slow swells and fine grain, all in the car's space
    big=fbm(P,1.6,3,seed=1); mid=fbm(P,6,4,seed=2); small=fbm(P,28,4,seed=3); fine=fbm(P,130,3,seed=4); grit=fbm(P,420,2,seed=5)
    bend=np.stack([fbm(P,60,2,seed=70)-.5,fbm(P,60,2,seed=71)-.5,fbm(P,60,2,seed=72)-.5,0*x],-1).astype('f4')*.016; Q=(P+bend).astype('f4')
    seat=np.exp(-(((x-SEAT[0])/.27)**2+((z-SEAT[1])/.25)**2)**1.6)*(part!=4)*flat_*(y<.95)
    # how much this place was rubbed, baked and hit
    wear=.50*(big-.5)*2.2+.75*(mid-.5)*2.2+.35*(small-.5)*2.2+.42*np.clip(edge,0,1.3)+.20*flat_+.22*np.exp(-dgap/.014)+.12*np.exp(-dseam/.012)+.32*seat
    def lost(seed,w,sizes=((16,.10,1.25),(38,.34,.95),(90,.62,.60),(210,.70,.30))):
        """flakes of several sizes, each kept or gone by how worn its place is; second: how near to a flake's edge"""
        gone=np.zeros(x.shape,'f4')
        for k,(f,share,need) in enumerate(sizes):
            a,b,n=cells(Q,f,seed+k*7); p=share*ss(need-.55,need+.55,w+.45*(fbm(P,f*.35,2,seed=seed+90+k)-.5)*2.2); gone=np.maximum(gone,(n<p).astype('f4'))
        return gone
    along=(5,26,170) if name in('top','wing') else (5,170,170)
    tilt=Q.copy(); tilt[...,0]=.956*Q[...,0]+.292*Q[...,1]+.21*Q[...,2]; tilt[...,1]=.956*Q[...,1]-.292*Q[...,0]; tilt[...,2]=.978*Q[...,2]-.21*Q[...,0]+.05*(small-.5); scrub=fbm(tilt,along,3,seed=20); scratch=ss(.70,.78,scrub+.12*(wear-.4))
    S,se=stripes(P,N,part); held=np.minimum(wear,.80)
    noStripe=np.maximum(lost(30,held-.52-.22*(x<-1.70)),scratch*ss(.2,.9,wear)); noStripe=np.maximum(noStripe,ss(.86,.94,mid+.20*wear))
    noWhite=lost(50,wear-.35-.24*(S>0)*(M==PAINT)+.30*np.exp(-dgap/.010)); deep=lost(80,wear-.66+.35*np.exp(-dgap/.007),((38,.3,.95),(90,.5,.7),(210,.6,.45)))
    # ---- white, gone chalky; the primer; the bare brown body
    col=np.ones(x.shape+(3,),'f4')*lin(214,218,217); col*=(.82+.36*small+.24*(fine-.5))[...,None]
    col=mix(col,lin(158,160,156),.55*ss(.50,.74,fbm(P,3.1,4,seed=6))); col=mix(col,lin(140,144,141),.50*ss(.50,.74,fbm(P,4.3,5,seed=7))); col=mix(col,lin(196,186,174),.24*ss(.52,.72,fbm(P,3.7,4,seed=19))); col=mix(col,lin(214,216,212),.55*ss(.58,.74,fbm(P,11,4,seed=8)))
    mott=fbm(Q,13,5,.62,seed=41); col=mix(col,lin(150,153,149),.34*ss(.50,.62,mott+.10*(big-.5))); mott=fbm(Q,26,4,.62,seed=42); col=mix(col,lin(116,117,111),.36*ss(.60,.68,mott+.12*(mid-.5))); grain=fbm(Q,70,3,.6,seed=43); col=mix(col,lin(222,224,220),.55*ss(.57,.67,grain)); col=mix(col,lin(122,118,106),.26*ss(.60,.69,1-grain))
    primer=lin(122,123,117)*(.85+.4*fine)[...,None]; brown=mix(lin(134,82,46)*np.ones_like(col),lin(80,50,33),ss(.4,.65,small))*(.75+.5*fine)[...,None]
    on=(S>0)&(M==PAINT); bleach=np.clip(.10+.62*flat_+.9*(mid-.5),0,1)
    fresh=np.stack([lin(0,0,0),lin(162,40,32),lin(22,38,72),lin(44,124,164)]); pale=np.stack([lin(0,0,0),lin(182,74,62),lin(46,62,98),lin(112,168,200)])
    sc=mix(fresh[S],pale[S],bleach)*(.80+.45*small)[...,None]; sc=mix(sc,col,np.where(S==3,.08,.04)+.16*ss(.50,.80,fbm(tilt,(6,44,44),4,seed=9)))
    keepS=on*(1-noStripe); col=mix(col,sc,keepS)
    faint=on*noStripe*(1-noWhite); col=mix(col,sc,faint*.10)                                         # a breath of the colour stays in the white
    col=mix(col,primer,noWhite); col=mix(col,brown,deep*noWhite)
    high=.00012*keepS+.00030*(1-noWhite)-.00018*deep*noWhite
    rim=np.clip(blur(noWhite,1.6)-noWhite,0,1)+.6*np.clip(blur(noStripe*on,1.4)-noStripe*on,0,1)*on; col*=(1-.42*np.clip(rim*1.6,0,1))[...,None]       # dirt sits in each flake's edge
    # ---- crazing: fine cracks where the sun baked the paint
    a,b,_=cells(Q,34,90); net=1-ss(.0,.045,b-a); a,b,_=cells(Q,80,91); net=np.maximum(net,.8*(1-ss(0,.07,b-a))); net*=ss(.50,.66,fbm(P,3.3,3,seed=10)+.10*flat_)*(1-noWhite); col*=(1-.50*net)[...,None]; high-=.0002*net
    bloom=blur(np.maximum(deep*noWhite,.5*net*ss(.5,.7,mid)).astype('f4'),.009/px); col=mix(col,lin(150,104,66),.36*np.clip(bloom*1.4,0,.8)*(.4+1.1*small))
    # ---- water: grey runs everywhere, brown from every gap and lid, rust from what rusts
    side=np.clip(1-flat_,0,1); ru=fbm(Q,(75,2.0,75),4,seed=11) if name not in('top','wing') else fbm(Q,(2.2,12,70),4,seed=12); rain=ss(.50,.74,ru+.14*(mid-.5))
    col=mix(col,lin(112,113,104),rain*(.30*side+.24*flat_)*(1-.6*seat)); 
    near=1.15*np.exp(-dgap/.021)*ss(.30,.60,mid)+.7*np.exp(-dseam/.022)*ss(.36,.62,small*.4+mid*.6); col=mix(col,lin(134,86,52),np.clip(.74*near*(.45+.9*fine),0,.80)*(1-.5*seat))
    if name in('top',): W_=np.maximum(runs(z,-np.abs(0*x)-(-x),[(q[1],q[0],q[3],q[4],q[5]) for q in TOP if q[2]<0],P,200),runs(z,-x,[(q[1],-q[0],q[3],q[4],q[5]) for q in TOP if q[2]>0],P,230))
    elif name in('left','right'): W_=runs(x+(.03 if name=='right' else 0),y,[(a+(.05*((k*37)%5-2) if name=='right' else 0),b,w,l,s) for k,(a,b,w,l,s) in enumerate(SIDE)],P,260 if name=='left' else 300)
    elif name=='front': W_=runs(z,y,[(-.60,.50,.03,.2,.8),(-.36,.52,.02,.16,.6),(-.13,.50,.02,.2,.8),(.12,.48,.016,.2,.8),(.30,.52,.03,.14,.6),(.52,.50,.02,.2,.8),(.70,.49,.03,.18,.8)],P,330)
    elif name=='rear': W_=runs(z,y,[(-.6,.72,.03,.3,.8),(-.2,.9,.03,.3,.7),(.25,.74,.02,.3,.8),(.62,.72,.03,.3,.8)],P,350)
    elif wing and name!='wing': W_=runs(x,y,[(1.98,1.14,.03,.2,.8),(2.12,1.16,.02,.2,.7)],P,370)
    else: W_=0*x
    if name=='top': W_*=(1-.8*seat)
    rust=np.clip(W_,0,1); col=mix(col,mix(mix(lin(170,130,88)*np.ones_like(col),lin(150,84,38),ss(.15,.50,rust)),lin(70,44,26),ss(.52,.95,rust*(.7+.6*fine))),np.clip(rust*1.5,0,.90)); high+=.00025*rust*fine
    # ---- dirt: black in the gaps, specks of lichen and soot
    col=mix(col,lin(50,43,30),np.clip(.92*np.exp(-dgap/.0045)+.5*np.exp(-dseam/.004)+.35*hollow*ss(.4,.6,small),0,.93))
    a,_,n=cells(Q,105,95); dens=ss(.40,.66,fbm(P,4.6,3,seed=13)+.10*(1-seat)); speck=(1-ss(.18,.34,a))*(n<.16+.34*dens)*(.35+.65*dens); a,_,n=cells(Q,240,96); speck=np.maximum(speck,(1-ss(.2,.36,a))*(n<.10+.45*dens)*.8*dens); speck*=(1-.8*seat); col=mix(col,lin(66,62,48),.72*speck); high+=.0003*speck
    a,_,n=cells(Q,30,97); lich=(1-ss(.22,.36,a+.25*(fine-.5)))*(n<.10*dens); col=mix(col,lin(158,160,128),.6*lich); high+=.0003*lich
    # ---- green: from below, in the shade, out of the gaps and down the runs
    low=ss(.62,.22,y); belt=np.exp(-np.clip(beltY(x)-y,0,1)/.09)*(y<beltY(x)) if not wing and name!='top' else 0*x
    green=.40*low*side+.34*belt*side+.34*np.exp(-dgap/.022)+.26*np.exp(-dseam/.028)+.16*rain+.22*hollow+(.20*np.exp(-np.abs(x+1.0)/.10)+.16*ss(.30,.52,np.abs(z))*(x>-.3) if name=='top' else 0)+(.25 if name in('legR','right') else 0)
    green=np.clip(green*ss(.30,.66,fbm(P,5.2,5,seed=14)*.65+small*.35)*1.30,0,1)*(1-.85*seat); col=mix(col,mix(lin(134,134,96)*np.ones_like(col),lin(82,86,48),ss(.35,.8,green*(.6+.8*fine))),np.clip(green,0,.72)); high+=.0002*green*fine
    # ---- mud thrown up from the ground
    if name not in('top','wing'):
        a,_,n=cells(Q,55,98); a2,_,n2=cells(Q,120,99); hgt=ss(.52,.20,y+.16*(mid-.5)); spl=np.maximum((1-ss(.25,.4,a))*(n<.5*hgt),(1-ss(.25,.42,a2))*(n2<.6*hgt)); wash=ss(.36,.15,y+.14*(mid-.5)+.05*(small-.5)); mud=np.clip(np.maximum(.75*spl,.88*wash*(.55+.6*fine)),0,.92)
        col=mix(col,lin(112,96,70)*(.75+.5*small)[...,None],mud); high+=.0005*mud*fine
    else: mud=0*x
    # ---- under moss it is damp and brown-green
    col=mix(col,mix(lin(96,78,48)*np.ones_like(col),lin(72,78,38),ss(.4,.6,small)),np.clip(mossy*(.35+.7*mid),0,.70))
    # ---- the seat: rubbed smooth, a little lighter
    col=mix(col,np.clip(col*1.10+.012,0,1),.7*seat)
    gloss=.10+.16*keepS+.10*(1-noWhite)*(1-green)+.10*seat-.05*mud; high+=.00035*(small-.5)+.00022*(fine-.5)+.00012*(grit-.5)
    # ================================================================ what is not paint
    def put(mask,co,hi,gl):
        k=mask
        if k.any(): col[k]=(co*np.ones_like(col))[k]; high[k]=(hi*np.ones_like(high))[k]; gloss[k]=(gl*np.ones_like(gloss))[k]
    dust=ss(.35,.7,.5*mid+.5*small+.22*flat_); r=lin(33,35,35)*(.75+.5*fine)[...,None]; r=mix(r,lin(88,89,82),.27*dust); r=mix(r,lin(78,84,50),np.clip(.30*ss(.54,.76,fbm(P,7,4,seed=15)+.12*low+.1*flat_),0,.8)); a,b,_=cells(Q,(60,60,60),92); cr=1-ss(0,.06,b-a); r*=(1-.45*cr*ss(.45,.6,mid))[...,None]
    r=mix(r,lin(112,96,70),.8*ss(.40,.14,y+.14*(mid-.5))); r=mix(r,lin(120,74,42),.5*np.clip(rust*1.6,0,1)); r=mix(r,lin(124,125,120),np.clip(.34*ss(.52,.76,fbm(P,16,4,seed=28)+.10*flat_)*(.2+.8*flat_),0,.5)); chip=ss(.86,1.10,np.clip(edge,0,1.4)*.50+1.5*(small-.5)+1.1*(fine-.5)+.5*(mid-.5)); r=mix(r,lin(132,132,126)*(.8+.4*fine)[...,None],.60*chip); put(M==RUBBER,r,.0002*(fine-.5)-.0002*cr,.12)
    # wheels: how far from the hub
    hx=np.where(x<0,-1.30,1.30); hy=np.where(x<0,.315,.317); rr=np.hypot(x-hx,y-hy); an=np.arctan2(y-hy,x-hx)
    T=lin(70,69,64)*(.72+.55*small)[...,None]; ring=np.stack([np.cos(an)*3,np.sin(an)*3,rr*0,0*x],-1).astype('f4'); a,b,_=cells(np.stack([an*14,rr*22,hx*3,0*x],-1).astype('f4'),1.0,93); cr=(1-ss(0,.05,b-a))*ss(.40,.6,mid+.1); T=mix(T,lin(120,114,96),.50*ss(.42,.7,mid*.6+fine*.4)); T=mix(T,lin(80,84,48),.6*ss(.48,.7,fbm(P,8,4,seed=16)+.1*low)); T*=(1-.6*cr)[...,None]
    T=mix(T,lin(104,88,62),.85*ss(.24,.05,y+.12*(mid-.5))); ribs=.0004*(np.abs(((rr-.262)*140)%1-.5)<.16)*((rr>.262)&(rr<.300)); put(M==TYRE,T,ribs-.0005*cr+.0002*(fine-.5),.08)
    R=lin(186,176,140)*(.80+.40*small)[...,None]; R=mix(R,lin(134,124,98),.7*ss(.45,.7,mid)); q=lost(120,wear-.42+.40*np.exp(-np.abs(rr-.222)/.008)); R=mix(R,lin(112,86,56)*(.7+.6*fine)[...,None],.75*q); wr=np.clip(fbm(np.stack([x*60,y*4,hx,0*x],-1).astype('f4'),1,4,seed=17)*1.0-.42,0,1)*2.4*ss(.32,.20,y+.0*x)+np.exp(-np.abs(rr-.076)/.012)*.8+np.exp(-np.abs(rr-.200)/.006)*.7; R=mix(R,lin(108,80,48),np.clip(wr*.8*(.4+small),0,.65)); R=mix(R,lin(92,88,56),.6*ss(.46,.68,fbm(P,9,4,seed=18)+.10*ss(.35,.1,y))); R=mix(R,lin(50,42,30),np.clip(.9*np.exp(-dgap/.005),0,.9)); R=mix(R,lin(108,92,66),.8*ss(.17,.06,y)); put(M==RIM,R,.0003*(1-q)+.0002*fine,.14)
    put(M==STEEL,mix(lin(120,84,56)*(.6+.8*fine)[...,None],lin(74,50,34),ss(.4,.6,small)),.0003*fine,.15)
    haze=ss(.40,.66,.5*mid+.5*small); put(M==AMBER,mix(lin(206,104,30)*np.ones_like(col),lin(126,96,62),.30+.55*haze),0,.35); put(M==CLEAR,mix(lin(150,156,152)*np.ones_like(col),lin(112,108,88),.35+.45*haze),0,.35); put(M==RED,mix(lin(140,34,28)*np.ones_like(col),lin(112,84,66),.25+.4*haze),0,.35)
    # ================================================================ glass: a film of dust, washed into runs; clearer where the wiper went; green and lichen at its foot and edges
    G=M==GLASS
    if G.any():
        dg=cv2.distanceTransform(G.astype('u1'),cv2.DIST_L2,5)*px; screen=(name=='top')&(np.abs(z)<.72)&(x<-.27)&(up>.5) if name=='top' else np.zeros_like(G)
        wash=fbm(P,(3.0,10,42),4,seed=21) if name=='top' else fbm(P,(44,3.0,30),4,seed=22); film=.54+.06*(wash-.5)*2.0+.13*(big-.5)*2+.07*(mid-.5)*2+.05*(fine-.5)*2; drip=ss(.62,.70,fbm(Q,(1.6,8,120),3,seed=27) if name=='top' else fbm(Q,(120,1.6,60),3,seed=27))*ss(.42,.62,mid); film+=.13*drip
        film+=.35*np.exp(-dg/.030)+.18*ss(.45,.7,fbm(P,3,3,seed=23))
        if name=='top':
            wd=np.hypot((x+.93)*1.20,z+.045); wa=np.arctan2(z+.045,(x+.93)*1.2); arc=ss(.665,.650,wd)*ss(.17,.19,wd)*ss(-1.52,-1.44,wa)*ss(1.42,1.34,wa); film=mix(film,film*.80-.05+.035*ss(.5,.7,fbm(np.stack([wd*160,wa*3,0*x,0*x],-1).astype('f4'),1,3,seed=24)),arc*screen); film+=.11*np.exp(-np.abs(wd-.657)/.007)*(.3+1.2*small)*ss(-1.5,-1.4,wa)*ss(1.4,1.3,wa)*screen
        else: film+=.22*ss(.94,.82,y)-.14
        film=np.clip(film,.10,.95); g=mix(lin(154,166,168)*np.ones_like(col),lin(142,151,142),ss(.45,.75,fbm(P,3,4,seed=25))); g=mix(g,lin(162,174,174),.14*ss(.52,.78,wash)); g=mix(g,lin(168,178,176),.30*drip); foot=np.exp(-dg/.022); g=mix(g,lin(92,98,56),np.clip(.85*foot*ss(.35,.62,small)+.20*ss(.66,.82,fbm(P,7,4,seed=26)),0,.85))
        a,_,n=cells(Q,70,100); dots=(1-ss(.18,.32,a))*(n<.05+.35*foot); g=mix(g,lin(150,152,120),.8*dots); film=np.maximum(film,.9*dots); a,_,n=cells(Q,190,101); dk=(1-ss(.2,.34,a))*(n<.10); g=mix(g,lin(70,70,54),.55*dk); g*=(.93+.14*small)[...,None]; put(G,g,.00015*dots,1-film)
    # ================================================================ moss as thin as velvet: round the cushions, out of the gaps, over paint and rubber alike
    lies=ss(-.10,.35,up) if not wing or name=='wing' else ss(.0,.5,up); m1=fbm(Q,48,4,.62,seed=110); m2=fbm(Q,150,3,.6,seed=111); vine=np.exp(-dgap/.0085)*ss(.50,.66,fbm(P,7.5,4,seed=112)+.08*(name=='top'))
    creep=ss(.50,.60,.62*np.clip(mossy*1.15,0,1)+.52*vine*lies+1.10*(m1-.5)+.45*(m2-.5))*np.clip(8*(mossy+vine*lies)-.35,0,1)*(1-.97*seat)*((M!=TYRE)&(M!=RIM)&(M!=DARK))
    t_=np.clip(.5+2.2*(fbm(P,26,3,seed=71)-.5)+1.4*(m2-.5),0,1)[...,None]; cool=np.clip((fbm(P,7,3,seed=75)-.44)*7,0,1); dead=np.clip((fbm(P,11,3,seed=73)-.56)*7,0,1)
    mc=mix(lin(60,62,27)*(1-t_)+lin(122,118,50)*t_,lin(46,58,30)*(1-t_)+lin(90,108,54)*t_,cool); mc=mix(mc,lin(108,84,50)*(.7+.6*t_),.8*dead)*(.62+.76*grit)[...,None]
    col=mix(col,mc,.94*creep); high+=creep*(.0004+.0011*(m2-.3)+.0009*(grit-.5)); gloss=gloss*(1-creep)+.02*creep
    col*=(1-dark)[...,None]
    print(f'{name}: {time.time()-t0:.1f} s, white stays {float((1-noWhite[M==PAINT]).mean()):.2f}, stripes stay {float(keepS[on].mean()) if on.any() else 0:.2f}'); return col.astype('f4'),high.astype('f4'),np.clip(gloss,0,1).astype('f4'),P,N,M

if __name__=='__main__':
    want=sys.argv[1].split(',') if len(sys.argv)>1 and sys.argv[1]!='all' else [c['name'] for c in CH]; v,i=mesh()
    f=BAKE+'/sheet.npz'; paint=np.full((AH,AW,3),.35,'f4'); relief=np.zeros((AH,AW),'f4'); gloss=np.full((AH,AW),.15,'f4')
    if len(want)<len(CH) and os.path.exists(f): q=np.load(f); paint,relief,gloss=q['p'].astype('f4'),q['r'].astype('f4'),q['g'].astype('f4')
    for c in CH:
        if c['name'] not in want: continue
        k,h,g,P,N,M=bake(c,v,i); X,Y,w,hh=c['r']; paint[Y:Y+hh,X:X+w]=code(k); relief[Y:Y+hh,X:X+w]=h; gloss[Y:Y+hh,X:X+w]=g
    np.savez(f,p=paint.astype('f2'),r=relief,g=gloss.astype('f2'))
    save_all(paint,relief,gloss)
