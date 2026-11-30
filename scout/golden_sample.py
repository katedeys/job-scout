"""Draw a stratified golden-set sample from a tracker dump for relevance labeling.

Blind by design: the page shows only what a candidate sees in a listing
(no Claude score, no rationale), so her labels are not anchored on the model.
Writes scout/data/golden/sample.json (with scores, for eval) and
scout/data/golden/items_batch.json (ArtifactData batch, without scores).

Usage: python3 -I scout/golden_sample.py scout/data/trk3011_all/jobs [n_per_score]
"""
import json, random, sys
from pathlib import Path

jobs_dir = Path(sys.argv[1]); per = int(sys.argv[2]) if len(sys.argv) > 2 else 10
out = Path(__file__).parent / "data" / "golden"; out.mkdir(parents=True, exist_ok=True)
rng = random.Random(20261130)

pool = []
for f in sorted(jobs_dir.glob("*.json")):
    j = json.loads(f.read_text()); j["id"] = f.stem
    if (isinstance(j.get("score"), (int, float)) and j.get("track") not in ("Нетворкинг", "Consulting")
            and not j["id"].startswith(("net-", "cons-"))):
        pool.append(j)

sample = []
for s in range(5, 10):
    bucket = [j for j in pool if int(j["score"]) == s]
    rng.shuffle(bucket)
    sample += bucket[:per]
rng.shuffle(sample)

keep = ("id", "company", "title", "location", "url", "salary", "track", "status", "score", "added")
(out / "sample.json").write_text(json.dumps([{k: j.get(k) for k in keep} for j in sample],
                                            ensure_ascii=False, indent=1))
batch = [{"op": "set", "path": f"items/{j['id']}",
          "data": {"order": i, "company": j.get("company") or "", "title": j.get("title") or "",
                   "location": j.get("location") or "", "url": j.get("url") or "",
                   "salary": j.get("salary") or ""}}
         for i, j in enumerate(sample)]
(out / "items_batch.json").write_text(json.dumps(batch, ensure_ascii=False))
from collections import Counter
print(len(sample), Counter(int(j["score"]) for j in sample), Counter(j["status"] for j in sample))
