#!/usr/bin/env python3
"""Vacancy digest for an invited user, scored by rules (no LLM calls).

  user_digest.py pick <user_dir> [--dry]   top-N unseen hh.ru vacancies as JSON; marks them seen unless --dry
  user_digest.py vacancy <hh_id>            one vacancy as plain text, for the "Разобрать" button

Rules live in <user_dir>/digest.json (private: queries, location gate, title include/exclude, company
exclude, salary floor, boosts). They came from Ekaterina's labels of 50 vacancies for this user:
the location gate alone took Spearman with her labels from 0.49 to 0.85.
"""
import html, json, random, re, sys, time, urllib.parse, urllib.request
from datetime import date
from pathlib import Path

UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131 Safari/537.36"
HOST = "https://novosibirsk.hh.ru"


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "ru"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def text(s):
    s = re.sub(r"<(br|/p|/li|/div)[^>]*>", "\n", s)
    s = html.unescape(re.sub(r"<[^>]+>", " ", s)).replace("\xa0", " ").replace(" ", " ")
    return re.sub(r"[ \t]+", " ", re.sub(r"\n\s*\n+", "\n", s)).strip()


def first(rx, s):
    m = re.search(rx, s, re.S)
    return text(m.group(1)) if m else ""


def cards(page, remote):
    for c in page.split('data-qa="vacancy-serp__vacancy"')[1:]:
        vid = re.search(r"/vacancy/(\d+)", c)
        if not vid:
            continue
        flat = text(c)
        sal = re.search(r"((?:от|до)\s+)?\d[\d ]{2,}(?:\s*[–-]\s*\d[\d ]{2,})?\s*₽", flat)
        exp = re.search(r"work-experience-(\w+)", c)
        loc = first(r'vacancy-serp__vacancy-address"[^>]*>(.*?)</span>', c)
        yield {"id": vid.group(1),
               "title": first(r'serp-item__title-text"[^>]*>(.*?)</span>', c),
               "company": first(r'vacancy-serp__vacancy-employer-text"[^>]*>(.*?)</span>', c),
               "salary": sal.group(0).strip() if sal else "",
               "exp": exp.group(1) if exp else "",
               "location": "удалённо" if remote else loc}


def money(s):
    nums = [int(n.replace(" ", "")) for n in re.findall(r"\d[\d ]{2,}", s)]
    return max(nums) if nums else None


def score(v, cfg):
    t = v["title"] + " " + v["company"]
    if not re.search(cfg["include"], v["title"], re.I) or re.search(cfg["exclude"], v["title"], re.I):
        return None
    if re.search(cfg["exclude_company"], v["company"], re.I):
        return None
    if v["location"] != "удалённо" and not re.search(cfg["locations_ok"], v["location"], re.I):
        return None
    top = money(v["salary"])
    if top is not None and top < cfg["min_salary"]:
        return None
    s = sum(p for rx, p in cfg["boost"] if re.search(rx, t, re.I))
    if top is not None:
        s += 2 if top >= 150000 else 1 if top >= 100000 else 0
    return s


def pick(udir, dry):
    udir = Path(udir)
    cfg = json.loads((udir / "digest.json").read_text())
    seen_f = udir / "digest_seen.json"
    seen = json.loads(seen_f.read_text()) if seen_f.exists() else {}
    pool = {}
    jobs = [(q, f"area=4", False) for q in cfg["queries"]] + \
           [(q, "area=113&schedule=remote", True) for q in cfg.get("remote_queries", [])]
    for (q, area, remote), page in [(j, pg) for j in jobs for pg in range(cfg.get("pages", 2))]:
        url = f"{HOST}/search/vacancy?text={urllib.parse.quote(q)}&{area}&page={page}"
        try:
            for v in cards(get(url), remote):
                pool.setdefault(v["id"], v)
        except Exception as e:
            print(f"skip {q}: {e}", file=sys.stderr)
        time.sleep(1 + random.random())
    ranked, dup = [], set()
    for v in pool.values():
        key = (v["company"].lower(), v["title"].lower())
        if v["id"] in seen or key in dup:
            continue
        s = score(v, cfg)
        if s is not None:
            dup.add(key); ranked.append({**v, "score": s})
    ranked.sort(key=lambda v: -v["score"])
    # better 2 good ones (or none, then the next cron day tries again) than 5 padded with filler
    out = [v for v in ranked if v["score"] >= cfg.get("min_score", 0)][:cfg.get("n", 5)]
    if not dry:
        for v in out:
            seen[v["id"]] = str(date.today())
        seen_f.write_text(json.dumps(seen, ensure_ascii=False))
    print(json.dumps({"pool": len(pool), "passed": len(ranked), "items": out}, ensure_ascii=False))


def vacancy(vid):
    p = get(f"{HOST}/vacancy/{vid}")
    parts = [first(r'data-qa="vacancy-title"[^>]*>(.*?)</h1>', p),
             first(r'data-qa="vacancy-company-name"[^>]*>(.*?)</a>', p),
             first(r'data-qa="vacancy-salary"[^>]*>(.*?)</div>', p),
             first(r'data-qa="vacancy-experience"[^>]*>(.*?)</span>', p),
             first(r'data-qa="vacancy-view-raw-address"[^>]*>(.*?)</(?:span|div)>', p)
             or first(r'data-qa="vacancy-view-location"[^>]*>(.*?)</p>', p),
             first(r'data-qa="work-formats-text"[^>]*>(.*?)</(?:p|div)>', p)]
    desc = first(r'data-qa="vacancy-description"[^>]*>(.*?)</div>\s*</div>', p) or \
        first(r'data-qa="vacancy-description"[^>]*>(.*)', p)[:4000]
    print("\n".join(x for x in parts if x) + f"\n{HOST}/vacancy/{vid}\n\n" + desc[:4000])


if __name__ == "__main__":
    if sys.argv[1] == "pick":
        pick(sys.argv[2], "--dry" in sys.argv)
    elif sys.argv[1] == "vacancy":
        vacancy(re.sub(r"\D", "", sys.argv[2]))
