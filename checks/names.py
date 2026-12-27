# Short commands by name in several voices, written to files only (nothing is played), with light room noise.
import subprocess,wave,array,random,os,sys
os.chdir(sys.argv[1]); random.seed(5)
have={l.split()[0] for l in subprocess.run(["say","-v","?"],capture_output=True,text=True).stdout.splitlines()}
V=[v for v in ("Rishi","Samantha","Daniel","Karen","Moira") if v in have]; print(V)
T=["Flick, open Safari.","Flick, stop.","Hey Flick, what's on my calendar today?","Flick, scroll down.","Flick, play some music.","Open my mail, Flick."]
for v in V:
    for i,t in enumerate(T):
        f=f"{v}{i}.wav"; subprocess.run(["say","-v",v,"-o",f,"--data-format=LEI16@16000",t],check=True)
        w=wave.open(f); a=array.array("h",w.readframes(w.getnframes())); w.close()
        o=[0]*16000+[int(x*.45) for x in a]+[0]*19000; o=[max(-32768,min(32767,int(x+random.gauss(0,60)))) for x in o]
        w=wave.open(f,"wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(array.array("h",o).tobytes()); w.close()
