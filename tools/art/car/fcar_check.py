# a test of the charts: squares of 1 cm (5 cm in a second tone), a mark on the left only, letters of colour for each chart
from fcar_save import *
paint=np.full((AH,AW,3),.5,'f4'); relief=np.zeros((AH,AW),'f4'); gloss=np.full((AH,AW),.2,'f4')
tint=[(.9,.8,.7),(.6,.8,.95),(.7,.95,.6),(.95,.6,.6),(.9,.9,.4),(.4,.9,.9),(.8,.6,.95),(.6,.6,.6)]
for k,c in enumerate(CH):
    x,y,w,h=c['r']; a=c['a0']+(np.arange(w)+.5)*c['t']; d=c['d0']+(np.arange(h)+.5)*c['t']; A,D=np.meshgrid(a,d)
    q=(np.floor(A*100)+np.floor(D*100))%2; q5=(np.floor(A*20)+np.floor(D*20))%2
    paint[y:y+h,x:x+w]=np.array(tint[k])*(.55+.25*q+.2*q5)[...,None]
    relief[y:y+h,x:x+w]=.0006*np.maximum(0,1-np.hypot((A*20)%1-.5,(D*20)%1-.5)*3)
x,y,w,h=CH[0]['r']; paint[y+int((.93+.3)/.00125):y+int((.93+.4)/.00125),x+900:x+1100]=(1,0,0)
save_all(paint,relief,gloss)
