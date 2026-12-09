import sys, csv, io
def daily(p):
    t = open(p, newline='').read().split('\r\n')
    i = t.index('"daily"'); rows = []
    h = t[i+1].split(',')
    for l in t[i+3:]:
        if l.startswith('"'): break
        if l: rows.append(l.split(','))
    return h, rows
cols = sys.argv[1].split(",")
runs = [daily(p) for p in sys.argv[3:]]
h = runs[0][0]
idx = [h.index(c) for c in cols]
d0, d1 = sys.argv[2].split("~")
print('Date', *[f"{c}@{k}" for k in range(len(runs)) for c in cols])
for rs in zip(*[r[1] for r in runs]):
    if d0 <= rs[0][0] <= d1:
        print(rs[0][0], *[rs[k][i] for k in range(len(runs)) for i in idx])
