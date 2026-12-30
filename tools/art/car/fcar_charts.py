# The car's flat pictures ("charts") in one 4096 x 2816 sheet, in the car's own metres. The same numbers stand in 87_field_car.metal (fcar_chart); fcar_charts.py metal prints them.
import ctypes, os, subprocess, sys, numpy as np
HERE=os.path.dirname(os.path.abspath(__file__)); W=os.path.dirname(HERE); BAKE=W+'/bake'
AW,AH=4096,2816
# name, across (x,y,z), down (x,y,z), toward the eye, where (across, down) begins in metres, size of a texel, place in the sheet x y w h
def ch(n,a,d,e,a0,d0,t,r): return dict(name=n,a=np.array(a,'f4'),d=np.array(d,'f4'),e=np.array(e,'f4'),a0=a0,d0=d0,t=t,r=r)
CH=[ch('top',(1,0,0),(0,0,1),(0,1,0),-2.295,-0.93,.00125,(0,0,3488,1488)),
    ch('left',(1,0,0),(0,-1,0),(0,0,1),-2.295,-1.12,.00125,(0,1488,3488,880)),
    ch('front',(0,0,1),(0,-1,0),(-1,0,0),-0.93,-0.72,.00125,(0,2368,1488,448)),
    ch('wing',(1,0.7,0),(0,0,1),(-0.7,1,0),2.46,-0.80,.00125,(3520,0,576,1280)),
    ch('legL',(1,0,0),(0,-1,0),(0,0,1),1.62,-1.28,.00125,(3520,1280,576,416)),
    ch('legR',(1,0,0),(0,-1,0),(0,0,1),1.62,-1.28,.00125,(3520,1696,576,416)),
    ch('right',(1,0,0),(0,-1,0),(0,0,-1),-2.295,-1.12,.0025,(1488,2368,1744,440)),
    ch('rear',(0,0,1),(0,-1,0),(1,0,0),-0.93,-1.06,.0025,(3248,2368,744,440))]
def lib():
    so=BAKE+'/fcar_lib.dylib'; src=HERE+'/fcar_lib.c'; os.makedirs(BAKE,exist_ok=True)
    if not os.path.exists(so) or os.path.getmtime(so)<os.path.getmtime(src): subprocess.check_call(['/usr/bin/clang','-O3','-ffast-math','-mcpu=native','-shared','-o',so,src])
    return ctypes.CDLL(so)
C=lib(); F=ctypes.POINTER(ctypes.c_float); fp=lambda a:a.ctypes.data_as(F); vec=lambda q:(ctypes.c_float*len(q))(*[float(x) for x in q])
def mesh(name='car'):
    b=open(f'{BAKE}/{name}.mesh','rb').read(); n,m=np.frombuffer(b,'u4',2); v=np.frombuffer(b,'f4',int(n)*8,8).reshape(-1,8).copy(); i=np.frombuffer(b,'u4',int(m),8+int(n)*32).copy(); return v,i
def flat(c,v,i,s=1):
    """the mesh as chart c sees it: position (w seen), normal (w material + 16 part), depth"""
    w,h=c['r'][2]//s,c['r'][3]//s; k=1/(c['t']*s); P=np.zeros((h,w,4),'f4'); N=np.zeros((h,w,4),'f4'); Z=np.zeros((h,w),'f4')
    C.flat(fp(v),i.ctypes.data_as(ctypes.POINTER(ctypes.c_uint32)),ctypes.c_long(len(i)//3),vec([*(c['a']*k),-c['a0']*k]),vec([*(c['d']*k),-c['d0']*k]),vec([*c['e'],0]),w,h,fp(P),fp(N),fp(Z),None,None); return P,N,Z
def fbm(P,f,oct=4,gain=.55,seed=1):
    f=(f,)*3 if np.isscalar(f) else f; o=np.empty(P.shape[:-1],'f4'); C.fbm(fp(P),ctypes.c_long(o.size),vec(f),oct,ctypes.c_float(gain),seed,fp(o)); return o
def cells(P,f,seed=1):
    f=(f,)*3 if np.isscalar(f) else f; a,b,d=(np.empty(P.shape[:-1],'f4') for _ in range(3)); C.cells(fp(P),ctypes.c_long(a.size),vec(f),seed,fp(a),fp(b),fp(d)); return a,b,d
if __name__=='__main__' and 'metal' in sys.argv:
    f=lambda x:('%.5g'%x)+('' if '.' in '%.5g'%x or 'e' in '%.5g'%x else '.0')
    print('constant FcarChart fcar_charts[%d] = {'%len(CH))
    for c in CH:
        x,y,w,h=c['r']; kx=1/(c['t']*AW); ky=1/(c['t']*AH)
        print('  { float4(%s), float4(%s), float3(%s) },   // %s'%(', '.join(map(f,[*(c['a']*kx),x/AW-c['a0']*kx])),', '.join(map(f,[*(c['d']*ky),y/AH-c['d0']*ky])),', '.join(map(f,c['e']/np.linalg.norm(c['e']))),c['name']))
    print('};')
