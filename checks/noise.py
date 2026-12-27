# Sounds a room makes with nobody speaking: typing, knocks, hum, hiss, breath, music-like tones, a cough-like burst.
import wave,array,random,math,os,sys
os.chdir(sys.argv[1]); random.seed(11); R=16000
def save(n,f,s=2.2,lead=1.2):
    o=[random.gauss(0,40) for _ in range(int(R*lead))]+[f(i/R)*32767+random.gauss(0,40) for i in range(int(R*s))]+[random.gauss(0,40) for _ in range(int(R*1.2))]
    w=wave.open(n+".wav","wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(R); w.writeframes(array.array("h",[max(-32768,min(32767,int(x))) for x in o]).tobytes())
for v in range(4):
    a=.03*(1+v)
    ks=[random.uniform(0,2.2) for _ in range(14)]
    save(f"typing{v}",lambda t:sum(a*4*random.uniform(-1,1)*math.exp(-(t-k)*90) for k in ks if 0<=t-k<.08))
    kn=[.2,.5,.8,1.3]; save(f"knock{v}",lambda t:sum(a*5*math.sin(2*math.pi*(110+20*v)*t)*math.exp(-(t-k)*25) for k in kn if t>=k))
    save(f"hum{v}",lambda t:a*(math.sin(2*math.pi*100*t)+.5*math.sin(2*math.pi*200*t)))
    lp=[0]
    def breath(t):
        lp[0]=lp[0]*.8+random.gauss(0,1)*.2; return a*1.5*lp[0]*max(0,math.sin(2*math.pi*.45*t))
    save(f"breath{v}",breath); save(f"hiss{v}",lambda t:random.gauss(0,a*.6))
    save(f"tune{v}",lambda t:a*math.sin(2*math.pi*[262,330,392,523][int(t*4)%4]*t))
    save(f"cough{v}",lambda t:random.gauss(0,1)*a*3*(math.exp(-t*9)+(math.exp(-(t-.5)*9) if t>.5 else 0)))
