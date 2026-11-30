"""Offline experiment: compare scoring prompts on the golden set.

Usage: python3 -I scout/golden_compare.py <sample.json> <labels dir> <name=run.json[:field]> ...
Each run is a JSON array [{id, <field>: N, ...}] from a blind replay; field defaults to "score".
"production" is always included from sample.json.
"""
import json, math, sys
from pathlib import Path

sample = {j["id"]: j for j in json.loads(Path(sys.argv[1]).read_text())}
labels = {f.stem: json.loads(f.read_text())["rel"] for f in Path(sys.argv[2]).glob("*.json")}
ids = [i for i in labels if i in sample]

def ranks(xs):
    o = sorted(range(len(xs)), key=lambda i: xs[i]); r = [0.0] * len(xs); i = 0
    while i < len(xs):
        j = i
        while j + 1 < len(xs) and xs[o[j + 1]] == xs[o[i]]: j += 1
        for k in range(i, j + 1): r[o[k]] = (i + j) / 2 + 1
        i = j + 1
    return r
def corr(a, b):
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    c = sum((x - ma) * (y - mb) for x, y in zip(a, b))
    return c / math.sqrt(sum((x - ma) ** 2 for x in a) * sum((y - mb) ** 2 for y in b))
def kappa(a, b):
    po = sum(x == y for x, y in zip(a, b)) / len(a)
    pe = sum((a.count(c) / len(a)) * (b.count(c) / len(b)) for c in set(a) | set(b))
    return (po - pe) / (1 - pe)
def dcg(g): return sum((2 ** r - 1) / math.log2(i + 2) for i, r in enumerate(g))

def evaluate(scores):
    s = [scores[i] for i in ids]; rel = [labels[i] for i in ids]
    # ties broken by id so the result is deterministic, not optimistic
    order = sorted(range(len(ids)), key=lambda k: (-s[k], ids[k]))
    gains = [rel[k] for k in order]; ideal = sorted(rel, reverse=True)
    a = [x >= 7 for x in s]; b = [x >= 2 for x in rel]; tp = sum(x and y for x, y in zip(a, b))
    return {"spearman": round(corr(ranks(s), ranks(rel)), 3),
            "ndcg@10": round(dcg(gains[:10]) / dcg(ideal[:10]), 3),
            "ndcg@20": round(dcg(gains[:20]) / dcg(ideal[:20]), 3),
            "kappa@7": round(kappa(a, b), 3),
            "precision@7": round(tp / max(1, sum(a)), 3), "recall@7": round(tp / max(1, sum(b)), 3)}

runs = {"production v1": {i: sample[i]["score"] for i in ids}}
for arg in sys.argv[3:]:
    name, spec = arg.split("=", 1)
    path, _, field = spec.partition(":")
    data = json.loads(Path(path).read_text())
    runs[name] = {d["id"]: d[field or "score"] for d in data}
res = {name: evaluate(sc) for name, sc in runs.items()}
w = max(map(len, res))
print(f'{"run":<{w}}  ' + "  ".join(f"{k:>11}" for k in next(iter(res.values()))))
for name, m in res.items():
    print(f"{name:<{w}}  " + "  ".join(f"{v:>11}" for v in m.values()))
