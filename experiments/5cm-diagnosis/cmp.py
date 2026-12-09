import sys
def sections(p):
    txt=open(p,newline='').read()
    out={};name=None;rows=[]
    for line in txt.split('\r\n'):
        if line.startswith('"') and line.endswith('"') and ',' not in line:
            if name: out[name]=rows
            name=line.strip('"');rows=[]
        elif line: rows.append(line.split(','))
    if name: out[name]=rows
    return out
runs=[sections(p) for p in sys.argv[1:]]
print('crop yields:', ' | '.join(sys.argv[1:]))
for rows in zip(*[r['crop'][2:] for r in runs]):
    print(f"  {rows[0][1]:32s}", '  '.join(f"{float(r[4]):8.1f}" for r in rows))
h=runs[0]['daily'][0]
def tot(r,c):
    i=h.index(c); return sum(float(x[i]) for x in r['daily'][2:] if x[i] not in ('',))
for c in ['Act_ET','Act_Ev','Tra','Recharge','NLeach','Infilt','RunOff']:
    print(f"  sum {c:10s}", '  '.join(f"{tot(r,c):9.1f}" for r in runs))
print('season means (days with crop):')
for c in ['NDef','TraDef','ActNup','SumNUp']:
    out=[]
    for r in runs:
        i=h.index(c); ci=h.index('Crop')
        v=[float(x[i]) for x in r['daily'][2:] if x[ci] and x[i] not in ('',)]
        out.append((sum(v)/len(v)) if c!='SumNUp' else max(v))
    print(f"  {c:8s}", '  '.join(f"{x:9.4f}" for x in out))
for crop in ['maize/silage maize','rye/winter rye']:
    for c in ['NDef','TraDef']:
        out=[]
        for r in runs:
            i=h.index(c); ci=h.index('Crop')
            v=[float(x[i]) for x in r['daily'][2:] if x[ci]==crop]
            out.append(sum(v)/len(v))
        print(f"  {crop[:12]:12s} {c:7s}", '  '.join(f"{x:7.4f}" for x in out))
