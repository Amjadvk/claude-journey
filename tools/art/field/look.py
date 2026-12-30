# look.py strip out.png [gain]: the baked strip as it will look about midday (a quick look, outside the app)
import sys, numpy as np
from PIL import Image
d=np.load(f'blender/out/{sys.argv[1]}.npz'); c=d['colour'].astype(np.float32); a=c[:,:,3:]; g=float(sys.argv[3]) if len(sys.argv)>3 else 0.64
far=np.minimum(d['far'],400)[:,:,None]; far=np.where(a>0.01,far,400); fog=1-np.exp(-far*far/(far+130)*0.30*0.0095); fog=1-(1-fog)*np.exp(-np.clip(far-np.minimum(np.percentile(np.where(a[:,:,0]>0.5,far[:,:,0],1e4),4,axis=0)[None,:,None],190)-7,0,60)*0.010); mist=np.array([.40,.42,.42])
x=c[:,:,:3]*g*(1-fog)+mist*fog*a+(1-a)*np.array([.42,.45,.48]); x=(x*(2.51*x+.03))/(x*(2.43*x+.59)+.14); x=np.where(x<.0031308,12.92*x,1.055*np.clip(x,1e-6,1)**(1/2.4)-.055)
Image.fromarray((np.clip(x,0,1)*255).astype(np.uint8)).save(sys.argv[2]); m=a[:,:,0]>0.98; print('mean of the leaves', c[m][:,:3].mean(0), 'cover', m.mean(), 'tone', (np.clip(x,0,1)*255)[m].mean(0))
