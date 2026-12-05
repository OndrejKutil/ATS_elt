"""Verify Greenhouse slugs: open board with jobs, and how many look like data roles."""
import re
import sys

import requests

API = "https://boards-api.greenhouse.io/v1/boards/{slug}/jobs"
DATA_ROLE = re.compile(r"\bdata\b|analytics|analyst|\bbi\b", re.I)

for slug in sys.argv[1:]:
    r = requests.get(API.format(slug=slug), timeout=15)
    if r.status_code != 200:
        print(f"{slug:22} {r.status_code}")
        continue
    jobs = r.json().get("jobs", [])
    n_data = sum(bool(DATA_ROLE.search(j["title"])) for j in jobs)
    print(f"{slug:22} jobs={len(jobs):4}  data_roles={n_data}")
