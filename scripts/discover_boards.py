"""Probe ATS job boards for a list of company names.

For each name, guess slugs and try Greenhouse, Ashby and Lever. Print every board
found, with total jobs, jobs in Europe and European data roles. Skips Greenhouse
slugs that are already in companies.json.

Usage: uv run python scripts/discover_boards.py scripts/candidates.txt
"""
import json
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import requests

DATA_ROLE = re.compile(r"\bdata\b|analytics|analyst|\bbi\b|business intelligence", re.I)
EUROPE = re.compile(
    r"europe|emea|germany|berlin|munich|hamburg|london|united kingdom|\buk\b|england|"
    r"ireland|dublin|amsterdam|netherlands|paris|france|spain|madrid|barcelona|portugal|"
    r"lisbon|porto|italy|milan|poland|warsaw|krak|czech|prague|brno|austria|vienna|"
    r"switzerland|zurich|sweden|stockholm|denmark|copenhagen|norway|oslo|finland|"
    r"helsinki|estonia|tallinn|lithuania|vilnius|romania|bucharest|belgium|brussels|"
    r"greece|athens|hungary|budapest",
    re.I,
)


def greenhouse(slug):
    r = requests.get(f"https://boards-api.greenhouse.io/v1/boards/{slug}/jobs", timeout=15)
    if r.status_code != 200:
        return None
    return [(j["title"], (j.get("location") or {}).get("name") or "") for j in r.json().get("jobs", [])]


def ashby(slug):
    r = requests.get(f"https://api.ashbyhq.com/posting-api/job-board/{slug}", timeout=15)
    if r.status_code != 200:
        return None
    return [(j.get("title", ""), j.get("location") or "") for j in r.json().get("jobs", [])]


def lever(slug, host):
    r = requests.get(f"https://{host}/v0/postings/{slug}?mode=json", timeout=15)
    if r.status_code != 200:
        return None
    data = r.json()
    if not isinstance(data, list):
        return None
    return [(p.get("text", ""), (p.get("categories") or {}).get("location") or "") for p in data]


ATS = {
    "greenhouse": greenhouse,
    "ashby": ashby,
    "lever": lambda s: lever(s, "api.lever.co"),
    "lever_eu": lambda s: lever(s, "api.eu.lever.co"),
}


def slug_candidates(name):
    base = re.sub(r"[^a-z0-9]", "", name.lower())
    return [base, base + "inc", base + "hq"]


def probe(name):
    found = []
    for ats, fetch in ATS.items():
        for slug in slug_candidates(name):
            if ats == "greenhouse" and slug in known:
                break
            try:
                jobs = fetch(slug)
            except (requests.RequestException, ValueError):
                jobs = None
            time.sleep(0.2)  # per thread: polite, ~8 requests/s overall
            if jobs is None:
                continue
            eu = [t for t, loc in jobs if EUROPE.search(loc)]
            eu_data = [t for t in eu if DATA_ROLE.search(t)]
            found.append((len(eu_data), len(eu), len(jobs), ats, slug, name))
            print(f"{ats:10} {slug:24} jobs={len(jobs):4} eu={len(eu):4} eu_data={len(eu_data):3}", flush=True)
            break  # first matching slug wins for this ATS
    print(f"  done: {name}", flush=True)
    return found


known = {c["slug"] for c in json.load(open("companies.json"))["companies"]}
names = [line.strip() for line in open(sys.argv[1]) if line.strip() and not line.startswith("#")]

with ThreadPoolExecutor(max_workers=8) as pool:
    hits = [h for found in pool.map(probe, names) for h in found]

print("\n--- sorted by European data roles ---")
for eu_data, eu, total, ats, slug, name in sorted(hits, reverse=True):
    print(f"{eu_data:3}  {eu:4}/{total:<4}  {ats:10} {slug:24} {name}")
