# prints how much of each chart the mesh fills, and shows materials
from fcar_charts import *
from PIL import Image
v,i=mesh(); m=v[:,3].astype(int); print('corners by material',np.bincount(m)); o=np.zeros((AH//2,AW//2,3),'u1')
col=np.array([(230,230,220),(60,60,60),(90,130,170),(30,30,30),(200,190,140),(0,0,0),(255,150,0),(200,230,255),(200,30,30),(120,120,120),(80,40,80),(255,255,0)],'f4')
t=np.array([],int)
for c in CH:
    part=v[i.reshape(-1,3)[:,0],7]; tri=i.reshape(-1,3)
    keep=(part==4) if c['name'] in('wing','legL','legR') else (part!=4)&(part!=5)
    if c['name']=='legL': keep&=v[tri[:,0],2]>.6
    if c['name']=='legR': keep&=v[tri[:,0],2]<-.6
    P,N,Z=flat(c,v,tri[keep].ravel().copy(),2); x,y,w,h=[q//2 for q in c['r']]; M=(N[...,3].astype(int))%16; sh=np.abs((N[...,:3]*c['e']).sum(-1))/np.linalg.norm(c['e'])
    o[y:y+h,x:x+w]=(col[M]*(.4+.6*sh[...,None])*(P[...,3:]>0)+(1-P[...,3:])*np.array([60,0,60])).astype('u1')
Image.fromarray(o).save(W+'/shots/see.png')
