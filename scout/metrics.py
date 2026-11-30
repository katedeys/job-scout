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

# ---------- 1b. Ranking metrics, recsys-style ----------
# Each day's batch is a ranked list (by Claude score). Graded relevance comes
# from what she did and what happened next. Undecided ("new") items are left out.
import math
REL = {"skipped": 0, "applied": 1, "rejected": 1, "replied": 2, "interview": 3, "offer": 4}
BOT = {"ATS fetcher", "LinkedIn alert", "Telegram channels", "job boards", "web / other"}

def dcg(rels):
    return sum((2 ** r - 1) / math.log2(i + 2) for i, r in enumerate(rels))

days = defaultdict(list)
for j in scored:
    if j["channel"] in BOT and j["status"] in REL and j.get("added"):
        days[j["added"][:10]].append(j)

per_day = []
for day, rows in sorted(days.items()):
    rows.sort(key=lambda j: -j["score"])
    rels = [REL[j["status"]] for j in rows]
    pos = sum(r > 0 for r in rels)
    rec = {"date": day, "n": len(rows), "relevant": pos}
    for k in (3, 5):
        ideal = dcg(sorted(rels, reverse=True)[:k])
        rec[f"ndcg@{k}"] = round(dcg(rels[:k]) / ideal, 3) if ideal else None
        rec[f"recall@{k}"] = round(sum(r > 0 for r in rels[:k]) / pos, 3) if pos else None
        top = rows[:k]
        rec[f"diversity@{k}"] = round(len({j["company"] for j in top}) / len(top), 3)
        rec[f"tracks@{k}"] = len({j.get("track") for j in top})
    per_day.append(rec)

def mean(key, rows):
    v = [r[key] for r in rows if r.get(key) is not None]
    return round(sum(v) / len(v), 3) if v else None

weeks = defaultdict(list)
for r in per_day:
    y, w, _ = __import__("datetime").date.fromisoformat(r["date"]).isocalendar()
    weeks[f"{y}-W{w:02d}"].append(r)

ranking = {
    "days": len(per_day),
    "days_with_relevant": sum(r["relevant"] > 0 for r in per_day),
    "mean": {k: mean(k, per_day) for k in
             ("ndcg@3", "ndcg@5", "recall@3", "recall@5", "diversity@5")},
    # cold start: how ranking quality moves as preferences get encoded
    "by_week": {w: {"lists": len(rs), "items": sum(r["n"] for r in rs),
                    "relevant": sum(r["relevant"] for r in rs),
                    "ndcg@5": mean("ndcg@5", rs), "recall@5": mean("recall@5", rs)}
                for w, rs in sorted(weeks.items())},
    "per_day": per_day,
}

# Offline → online: does the score predict employer response, not just her click?
resp_by_score = defaultdict(lambda: [0, 0])
for j in scored:
    if j["status"] in APPLIED:
        resp_by_score[int(j["score"])][1] += 1
        resp_by_score[int(j["score"])][0] += j["status"] in RESPONDED
offline_online = {s: {"applied": t, "responded": r} for s, (r, t) in sorted(resp_by_score.items())}

# ---------- 1c. Retrieval coverage ----------
# Roles she applied to that the agent did NOT surface: was the company even in the catalog?
catalog = set()
for line in (Path(__file__).parent / "companies.tsv").read_text().splitlines():
    if line and not line.startswith("#"):
        catalog.add(line.split("\t")[1].strip().lower())
external = [j for j in jobs if j["channel"] in {"self-applied (mail import)", "recruiter / inbound"}
            and j["status"] in APPLIED]
in_cat = [j for j in external if (j.get("company") or "").strip().lower() in catalog]
coverage = {
    "external_applied": len(external),
    "company_in_catalog": len(in_cat),
    "catalog_coverage": round(len(in_cat) / len(external), 3) if external else None,
    "missed_although_in_catalog": sorted({j["company"] for j in in_cat}),
    "catalog_size": len(catalog),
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
    "ranking": ranking,
    "offline_online": offline_online,
    "retrieval_coverage": coverage,
    "funnel_by_channel": funnel,
    "by_track": by_track,
    "runs": runs,
    "data_quality": dq,
    "pipeline_positives": [{k: j.get(k) for k in ("company", "title", "status", "channel", "score")}
                           for j in jobs if j["status"] in POSITIVE],
}
out_path.write_text(json.dumps(out, ensure_ascii=False, indent=1))
show = {k: out[k] for k in ("offline_online", "retrieval_coverage", "data_quality")}
show["ranking"] = {k: v for k, v in ranking.items() if k != "per_day"}
show["auc"] = {k: scoring[k]["auc"] for k in ("all_decided", "explicit_only")}
print(json.dumps(show, ensure_ascii=False, indent=1))
print("runs:", len(runs), "→", out_path)
