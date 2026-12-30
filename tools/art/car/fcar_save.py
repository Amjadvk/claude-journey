# saves the three pictures of the sheet as the app wants them
import subprocess, numpy as np
from PIL import Image
from fcar_charts import *
ART=W+'/journey/Art'
def save(name,a,q):
    if a.ndim==2: a=np.repeat(a[...,None],3,2)      # (grey ones too are saved as colour pictures: only those the chip unpacks by itself, three times as fast)
    p=f'{BAKE}/{name}.png'; Image.fromarray(a).save(p,compress_level=1)
    subprocess.check_call(['/usr/bin/sips','-s','format','heic','-s','formatOptions',str(q),p,'--out',f'{ART}/{name}.heic'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    print(name,a.shape,os.path.getsize(f'{ART}/{name}.heic')//1024,'KB')
def save_all(paint,relief,gloss,q=(62,55,50)):      # paint: 0…1 sRGB; relief: metres; gloss 0…1
    import cv2
    b=lambda x:np.clip(x*255+.5,0,255).astype('u1')
    save('fcar_paint',b(paint),q[0]); save('fcar_relief',b(relief/.004+.5),q[1]); save('fcar_gloss',b(cv2.resize(gloss,(AW//2,AH//2),interpolation=cv2.INTER_AREA)),q[2])
