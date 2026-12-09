import sys
def daily(p):
    t = open(p, newline='').read().split('\r\n')
    i = t.index('"daily"'); h = t[i+1].split(','); rows = []
    for l in t[i+3:]:
        if l.startswith('"'): break
        if l: rows.append(l.split(','))
    return h, rows
runs = [daily(p) for p in sys.argv[1:]]
def trans(h, rows):
    ci, si = h.index('Crop'), h.index('Stage'); out = {}; prev = None
    for r in rows:
        key = (r[ci], r[si])
        if r[ci] and key != prev and (r[ci], r[si]) not in out: out[key] = r[0]
        prev = key
    return out
ts = [trans(*r) for r in runs]
keys = sorted(set().union(*ts), key=lambda k: min(t.get(k, '9999') for t in ts))
print('crop/stage', *sys.argv[1:])
for k in keys:
    print(f"{k[0][:22]:22s} {k[1]}", *[t.get(k, '-') for t in ts])
