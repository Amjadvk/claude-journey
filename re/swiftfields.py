#!/usr/bin/env python3
"""Reconstruct Swift struct/enum field names from a Mach-O's reflection metadata (read via dyld_info)."""
import subprocess, struct, re, sys
F = sys.argv[1]
SECS = ['__swift5_fieldmd','__swift5_reflstr','__swift5_typeref','__swift5_types','__const','__cstring','__swift5_assocty','__swift5_proto']
mem = {}
for s in SECS:
    out = subprocess.run(['dyld_info','-section_bytes','__TEXT',s,F],capture_output=True,text=True).stdout
    for line in out.splitlines():
        m = re.match(r'^0x([0-9A-Fa-f]+):\s+((?:[0-9A-Fa-f]{2}\s*)+)$', line.strip())
        if not m: continue
        a = int(m.group(1),16)
        for i,b in enumerate(m.group(2).split()): mem[a+i]=int(b,16)
def rd(a,n): return bytes(mem.get(a+i,0) for i in range(n))
def i32(a): return struct.unpack('<i',rd(a,4))[0]
def u32(a): return struct.unpack('<I',rd(a,4))[0]
def u16(a): return struct.unpack('<H',rd(a,2))[0]
def cstr(a):
    out=bytearray()
    while a in mem and mem[a]!=0 and len(out)<200: out.append(mem[a]); a+=1
    return out.decode('latin1')
def ctx_name(d):  # nominal type descriptor -> name
    try: return cstr(d+8+i32(d+8))
    except: return '?'
def parent_chain(d):
    names=[]
    for _ in range(4):
        names.append(ctx_name(d))
        p=i32(d+4)
        if p==0: break
        d=(d+4+p)&~1
        # parent may be indirect; stop if unreadable
        if d not in mem: break
    return '.'.join(reversed(names))
def mangled(a):
    out=[]; 
    while True:
        if a not in mem: out.append('…'); break
        b=mem[a]
        if b==0: break
        if 1<=b<=0x17:
            rel=i32(a+1); tgt=a+1+rel
            if b==1:  out.append('<'+ctx_name(tgt)+'>')
            elif b==2: # indirect
                ptr=tgt; out.append('<ind:'+hex(ptr)+'>')
            else: out.append('<ref%d>'%b)
            a+=5; continue
        out.append(chr(b)); a+=1
    return ''.join(out)
base=min(a for a in mem if True)
# walk fieldmd section
fm_start=min(a for a in mem if 0)  if False else None
fm=[a for a in mem]
# locate fieldmd range from dyld_info segments
seg=subprocess.run(['dyld_info','-segments',F],capture_output=True,text=True).stdout
m=re.search(r'0x([0-9A-Fa-f]+)\s+__swift5_fieldmd\s+(\d+)',seg)
start=int(m.group(1),16); size=int(m.group(2))
# dyld_info prints a VA in the "unslid" space shown in -segments; section_bytes uses cache VAs. align:
first=min(mem)
# the section bytes listing starts at the real cache VA of fieldmd; find it as lowest address among fieldmd dump
fm_dump=subprocess.run(['dyld_info','-section_bytes','__TEXT','__swift5_fieldmd',F],capture_output=True,text=True).stdout
a0=int(re.search(r'^0x([0-9A-Fa-f]+):',fm_dump,re.M).group(1),16)
p=a0; end=a0+size; res=[]
while p<end:
    kind=u16(p+8); rec=u16(p+10); n=u32(p+12)
    if rec not in (12,) or n>64: p+=4; continue
    tname=mangled(p+i32(p))
    fields=[]
    for i in range(n):
        r=p+16+i*12
        flags=u32(r); fn=cstr(r+8+i32(r+8)); ft=mangled(r+4+i32(r+4)) if i32(r+4)!=0 else ''
        fields.append((fn,ft,flags))
    res.append((p,kind,tname,fields)); p+=16+n*12
for p,kind,tname,fields in res:
    print(f"{hex(p)} kind={kind} {tname}")
    for fn,ft,fl in fields: print(f"      {fn}: {ft}")
