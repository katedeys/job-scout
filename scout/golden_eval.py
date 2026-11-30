"""Compare Claude's score with her blind golden-set labels.

Usage: python3 -I scout/golden_eval.py scout/data/golden/sample.json scout/data/golden/labels_raw/labels
"""
import json, math, sys
from collections import Counter
from pathlib import Path

sample = {j["id"]: j for j in json.loads(Path(sys.argv[1]).read_text())}
labels = {f.stem: json.loads(f.read_text()) for f in Path(sys.argv[2]).glob("*.json")}
rows = [dict(sample[i], rel=l["rel"], tags=l.get("tags", [])) for i, l in labels.items()
        if i in sample and isinstance(l.get("rel"), int)]
n = len(rows)

def ranks(xs):
    order = sorted(range(len(xs)), key=lambda i: xs[i]); r = [0.0] * len(xs); i = 0
    while i < len(xs):
        j = i
        while j + 1 < len(xs) and xs[order[j + 1]] == xs[order[i]]: j += 1
        for k in range(i, j + 1): r[order[k]] = (i + j) / 2 + 1
        i = j + 1
    return r
def pearson(a, b):
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    cov = sum((x - ma) * (y - mb) for x, y in zip(a, b))
    return cov / math.sqrt(sum((x - ma) ** 2 for x in a) * sum((y - mb) ** 2 for y in b))
def kappa(a, b):
    po = sum(x == y for x, y in zip(a, b)) / len(a)
    pe = sum((a.count(c) / len(a)) * (b.count(c) / len(b)) for c in set(a) | set(b))
    return (po - pe) / (1 - pe)
def dcg(g): return sum((2 ** r - 1) / math.log2(i + 2) for i, r in enumerate(g))

score = [r["score"] for r in rows]; rel = [r["rel"] for r in rows]
out = {"n": n, "her_labels": dict(sorted(Counter(rel).items())),
       "spearman": round(pearson(ranks(score), ranks(rel)), 3)}

# binary: does Claude's "worth showing" (>=7) match her "would apply" (>=2)?
for t in (7, 8):
    a = [s >= t for s in score]; b = [x >= 2 for x in rel]
    tp = sum(x and y for x, y in zip(a, b))
    out[f"binary@score>={t}"] = {"kappa": round(kappa(a, b), 3),
        "precision": round(tp / max(1, sum(a)), 3), "recall": round(tp / max(1, sum(b)), 3),
        "flagged": sum(a), "her_positives": sum(b)}

ranked = sorted(rows, key=lambda r: -r["score"])
gains = [r["rel"] for r in ranked]; ideal = sorted(rel, reverse=True)
pos = sum(x >= 2 for x in rel)
out["ranking"] = {f"ndcg@{k}": round(dcg(gains[:k]) / dcg(ideal[:k]), 3) for k in (5, 10, 20)}
out["ranking"].update({f"recall@{k}": round(sum(x >= 2 for x in gains[:k]) / max(1, pos), 3) for k in (10, 20)})
# random baseline: expected nDCG@10 if shuffled = mean gain spread evenly
mean_gain = sum(2 ** r - 1 for r in rel) / n
out["ranking"]["ndcg@10_random"] = round(mean_gain * sum(1 / math.log2(i + 2) for i in range(10)) / dcg(ideal[:10]), 3)

out["mean_rel_by_score"] = {s: round(sum(r["rel"] for r in rows if r["score"] == s) /
                                     max(1, sum(r["score"] == s for r in rows)), 2) for s in range(5, 10)}
out["confusion_score_x_rel"] = {s: dict(Counter(r["rel"] for r in rows if r["score"] == s)) for s in range(5, 10)}

# her consistency with her own past behaviour in the tracker
past = [r for r in rows if r["status"] != "new"]
applied = lambda r: r["status"] in ("applied", "rejected", "replied", "interview", "offer")
out["self_consistency"] = {"with_past_decision": len(past),
    "applied_then_rel>=2": sum(applied(r) and r["rel"] >= 2 for r in past), "applied": sum(applied(r) for r in past),
    "skipped_then_rel>=2": sum(not applied(r) and r["rel"] >= 2 for r in past), "skipped": sum(not applied(r) for r in past)}

key = lambda r: f'{r["company"]} — {r["title"]} [{r["location"]}]'
out["overrated"] = [f'⭐{r["score"]} → {r["rel"]}: {key(r)}' for r in sorted(rows, key=lambda r: r["rel"] - r["score"] / 3)[:8] if r["score"] >= 7 and r["rel"] <= 1]
out["underrated"] = [f'⭐{r["score"]} → {r["rel"]}: {key(r)}' for r in rows if r["score"] <= 6 and r["rel"] >= 2]
Path(sys.argv[1]).with_name("eval_v1.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))
print(json.dumps(out, ensure_ascii=False, indent=1))
