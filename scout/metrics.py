"""Product metrics for the job-scout agent.

Reads a tracker dump (one JSON per job, ArtifactData export) and runs.log,
writes scout/data/metrics.json for the dashboard.

Usage: python3 -I scout/metrics.py scout/data/trk3011_all/jobs scout/data/runs.log
"""
import json, re, sys
from collections import Counter, defaultdict
from pathlib import Path

jobs_dir, runs_log = Path(sys.argv[1]), Path(sys.argv[2])
out_path = Path(__file__).parent / "data" / "metrics.json"

# id prefix → how the role reached the pipeline (documented in docs/tracker.md)
ATS = {"gh", "lv", "ab", "wk", "sr", "rc", "pp", "bh", "tt", "ps"}
def channel(doc_id, source):
    p = doc_id.split("-")[0]
    s = (source or "").lower()
    if p == "net":
        return "networking"
    if p in {"inbound", "ref"} or "рекрутер" in s or "входящ" in s or "реферал" in s:
        return "recruiter / inbound"
    if p == "mail" or doc_id.startswith("manual"):
        return "self-applied (mail import)"
    if p == "li" or "linkedin" in s or "алерт" in s:
        return "LinkedIn alert"
    if p == "tg" or "telegram" in s:
        return "Telegram channels"
    if p in ATS:
        return "ATS fetcher"
    if p == "sam":
        return "job boards"
    if p == "cons":
        return "consulting"
    return "web / other"

APPLIED = {"applied", "replied", "interview", "offer", "rejected"}
RESPONDED = {"replied", "interview", "offer", "rejected"}
POSITIVE = {"replied", "interview", "offer"}

jobs = []
for f in sorted(jobs_dir.glob("*.json")):
    d = json.loads(f.read_text())
    d["id"] = f.stem
    d["channel"] = channel(d["id"], d.get("source"))
    notes = d.get("notes") or ""
    d["auto_stale"] = d.get("status") == "skipped" and "авто: устарела" in notes
    jobs.append(d)

# ---------- 1. Scoring eval: Claude score vs her decision ----------
# Only roles the agent scored and she actually ruled on. Auto-stale skips are
# implicit negatives (she let it expire), kept separate from explicit skips.
scored = [j for j in jobs if isinstance(j.get("score"), (int, float))
          and j["channel"] not in {"networking", "consulting"}]
decided = [j for j in scored if j["status"] in APPLIED or j["status"] == "skipped"]
explicit = [j for j in decided if not j["auto_stale"]]

def eval_set(rows):
    by_score = defaultdict(lambda: [0, 0])  # score → [applied, total]
    for j in rows:
        s = int(j["score"])
        by_score[s][1] += 1
        by_score[s][0] += j["status"] in APPLIED
    thresholds = {}
    for t in range(4, 10):
        pred = [j for j in rows if j["score"] >= t]
        pos = [j for j in rows if j["status"] in APPLIED]
        tp = sum(j["status"] in APPLIED for j in pred)
        thresholds[t] = {
            "flagged": len(pred),
            "precision": round(tp / len(pred), 3) if pred else None,
            "recall": round(tp / len(pos), 3) if pos else None,
        }
    # AUC via pairwise comparison (ties = 0.5)
    p = [j["score"] for j in rows if j["status"] in APPLIED]
    n = [j["score"] for j in rows if j["status"] not in APPLIED]
    auc = (sum((a > b) + 0.5 * (a == b) for a in p for b in n) / (len(p) * len(n))
           if p and n else None)
    return {
        "n": len(rows), "applied": len(p), "skipped": len(n),
        "auc": round(auc, 3) if auc is not None else None,
        "apply_rate_by_score": {s: {"applied": a, "total": t, "rate": round(a / t, 3)}
                                for s, (a, t) in sorted(by_score.items())},
        "thresholds": thresholds,
    }

scoring = {
    "all_decided": eval_set(decided),
    "explicit_only": eval_set(explicit),
    "auto_stale_share_of_skips": round(
        sum(j["auto_stale"] for j in decided) /
        max(1, sum(j["status"] == "skipped" for j in decided)), 3),
    "undecided_backlog": sum(j["status"] == "new" for j in scored),
}

# ---------- 2. Outcome funnel by channel ----------
funnel = {}
for ch in sorted({j["channel"] for j in jobs}):
    rows = [j for j in jobs if j["channel"] == ch]
    st = Counter(j["status"] for j in rows)
    applied = sum(st[s] for s in APPLIED)
    funnel[ch] = {
        "in_tracker": len(rows),
        "applied": applied,
        "responded": sum(st[s] for s in RESPONDED),
        "positive": sum(st[s] for s in POSITIVE),
        "interview_plus": st["interview"] + st["offer"],
        "offer": st["offer"],
        "positive_rate": round(sum(st[s] for s in POSITIVE) / applied, 3) if applied else None,
    }

by_track = {}
for tr in sorted({j.get("track") or "—" for j in jobs}):
    rows = [j for j in jobs if (j.get("track") or "—") == tr]
    st = Counter(j["status"] for j in rows)
    by_track[tr] = {"in_tracker": len(rows), "applied": sum(st[s] for s in APPLIED),
                    "positive": sum(st[s] for s in POSITIVE)}

# ---------- 3. Pipeline throughput from runs.log ----------
num = lambda key, line: (int(m.group(1)) if (m := re.search(rf"\b{key}=(\d+)", line)) else None)
runs = []
for line in runs_log.read_text().splitlines():
    m = re.match(r"(\d{4}-\d{2}-\d{2})", line)
    if not m:
        continue
    runs.append({"date": m.group(1), **{k: num(k, line) for k in
                 ("fetched", "relevant", "new", "assessed", "kept")},
                 "gmail_ok": "gmail=ok" in line})

# ---------- 4. Data quality ----------
dq = {
    "distinct_source_strings": len({j.get("source") for j in jobs}),
    "distinct_channels_after_normalization": len(funnel),
    "applied_without_applied_at": sum(j["status"] in APPLIED and not j.get("applied_at")
                                      for j in jobs),
    "scored_share": round(len(scored) / max(1, len([j for j in jobs
                          if j["channel"] not in {"networking", "consulting"}])), 3),
}

status_counts = Counter(j["status"] for j in jobs)
out = {
    "generated_from": str(jobs_dir),
    "totals": {"jobs": len(jobs), "status": dict(status_counts)},
    "scoring_eval": scoring,
    "funnel_by_channel": funnel,
    "by_track": by_track,
    "runs": runs,
    "data_quality": dq,
    "pipeline_positives": [{k: j.get(k) for k in ("company", "title", "status", "channel", "score")}
                           for j in jobs if j["status"] in POSITIVE],
}
out_path.write_text(json.dumps(out, ensure_ascii=False, indent=1))
print(json.dumps({k: out[k] for k in ("totals", "scoring_eval", "funnel_by_channel", "data_quality",
                                      "pipeline_positives")}, ensure_ascii=False, indent=1))
print("runs:", len(runs), "→", out_path)
