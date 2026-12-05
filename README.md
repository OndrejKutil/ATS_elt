# ATS_elt

Daily snapshots of ~140 European tech companies' job boards, modelled into posting
lifecycles and skill demand for data roles.

Python · Airflow · Raspberry Pi · GCS · BigQuery · dbt · Terraform

## Why

Most of my experience is downstream: the data is already loaded, and I take it from
there. This project is the upstream half: ingestion, raw storage, incremental state,
orchestration, cloud infrastructure.

**Question:** what do data engineering and analytics engineering roles in European tech
actually demand, and how does that change over time?

## Pipeline

```
Pi / Airflow, daily 07:00
  extractor.py  ──►  data/extracted/dt=…/{slug}__{run_id}.json.gz   + run log
  upload.py     ──►  gs://ats-elt-raw/
  dbt build     ──►  BigQuery: external tables ─► staging ─► intermediate ─► marts
```

| Layer          | What                                                            |
|----------------|-----------------------------------------------------------------|
| Sources        | Greenhouse (112 boards), Ashby (29 boards), public APIs         |
| Raw            | gzipped JSON in GCS, partitioned by `dt=`                        |
| Warehouse      | BigQuery, datasets `ats` (prod) and `ats_dev`                    |
| Transformation | dbt: per-source staging, lifecycle, roles, skills               |
| Orchestration  | Airflow on a Raspberry Pi, systemd                              |
| Infrastructure | Terraform: bucket, datasets, service account, IAM               |

## Models

```
raw.snapshots ─┬─► stg_greenhouse__job_snapshots ─┐
  (GCS)        ├─► stg_ashby__job_snapshots ──────┴─► stg_job_snapshots ─► int_job_lifecycle ─┐
               ├─► stg_greenhouse__job_content ───┐                                           │
               └─► stg_ashby__job_content ────────┴─► stg_job_content ───► int_job_content ───┤
                                                                               │              │
raw.runs ────────► stg_run_log ──────────────────────► int_job_lifecycle       ▼              │
                                                          seeds/skills ─► int_content_skills ─┤
                                                          seeds/roles ────────────────────────┤
                                                                                               ▼
                                                                     marts_job_postings ─► marts_job_skills
```

| Layer        | Model                           | One row per                 | Materialization              |
|--------------|---------------------------------|-----------------------------|------------------------------|
| staging      | `stg_greenhouse__job_snapshots` | posting × run               | incremental, overwrite by `dt` |
|              | `stg_ashby__job_snapshots`      | posting × run               | incremental, overwrite by `dt` |
|              | `stg_job_snapshots`             | posting × run, all sources  | view (union)                 |
|              | `stg_greenhouse__job_content`   | distinct description        | incremental, merge           |
|              | `stg_ashby__job_content`        | distinct description        | incremental, merge           |
|              | `stg_job_content`               | distinct description        | view (union)                 |
|              | `stg_run_log`                   | company × run               | table                        |
| intermediate | `int_job_lifecycle`             | posting                     | table                        |
|              | `int_job_content`               | distinct description        | table                        |
|              | `int_content_skills`            | description × skill         | table                        |
| marts        | `marts_job_postings`            | posting                     | table                        |
|              | `marts_job_skills`              | posting × skill             | table                        |

Seeds: `roles.csv` (title → role, by priority), `skills.csv` (skill → regex).

## Run

```bash
# extract + upload
uv run python dags/python/extractor.py
GOOGLE_APPLICATION_CREDENTIALS=~/.config/ats/sa-key.json uv run python dags/python/upload.py

# dbt (from dbt/)
uv run dbt build                       # prod
uv run dbt build --target bq_dev       # dev
DBT_MAX_BYTES_BILLED=10000000000 uv run dbt build --full-refresh   # full rebuild

# airflow
sudo cp deploy/airflow@.service /etc/systemd/system/
sudo systemctl enable --now airflow@scheduler airflow@dag-processor airflow@api-server

# infra (from infra/)
terraform init && terraform apply
uv run dbt run-operation stage_external_sources --target bq_admin   # external tables, once
```

## Structure

```
ATS_elt/
├── companies.json                       boards: slug, ats, verified
├── pyproject.toml
│
├── dags/
│   ├── job_postings_pipeline.py         DAG: extract >> upload >> dbt build
│   └── python/
│       ├── extractor.py                 fetch boards, write snapshots + run log
│       └── upload.py                    sync data/ to GCS
│
├── scripts/
│   ├── discover_boards.py               find boards on Greenhouse / Ashby / Lever
│   ├── verify_slugs.py                  check Greenhouse slugs by job count
│   └── candidates.txt                   company names to probe
│
├── deploy/
│   └── airflow@.service                 systemd: scheduler, dag-processor, api-server
│
├── infra/
│   └── main.tf                          bucket, datasets, service account, IAM
│
└── dbt/
    ├── dbt_project.yml
    ├── profiles.yml                     targets: bq (prod), bq_dev, bq_admin
    ├── packages.yml                     dbt_utils, dbt_external_tables
    ├── seeds/
    │   ├── roles.csv
    │   └── skills.csv
    ├── macros/
    │   ├── job_content_hash.sql         Greenhouse: what counts as the same posting
    │   ├── ashby_content_hash.sql       Ashby: same, for its fields
    │   ├── split_locations.sql          Greenhouse location string → array
    │   ├── ashby_locations.sql          Ashby primary + secondary locations
    │   ├── sorted_names.sql             departments / offices → sorted array
    │   ├── strip_html.sql               HTML description → plain text
    │   ├── html_unescape.sql
    │   ├── regex_replace_all.sql
    │   └── incremental_watermark.sql    literal date for partition pruning
    └── models/
        ├── staging/
        │   ├── _sources.yml             external tables over GCS
        │   ├── _models.yml              tests
        │   ├── stg_greenhouse__job_snapshots.sql
        │   ├── stg_greenhouse__job_content.sql
        │   ├── stg_ashby__job_snapshots.sql
        │   ├── stg_ashby__job_content.sql
        │   ├── stg_job_snapshots.sql
        │   ├── stg_job_content.sql
        │   └── stg_run_log.sql
        ├── intermediate/
        │   ├── int_job_lifecycle.sql
        │   ├── int_job_content.sql
        │   └── int_content_skills.sql
        └── marts/
            ├── _models.yml
            ├── marts_job_postings.sql
            └── marts_job_skills.sql
```

Local extractor output (gitignored, mirrored to GCS):

```
data/
├── extracted/dt=YYYY-MM-DD/{slug}__{run_id}.json.gz   one snapshot per company per run
└── runs/
    ├── {run_id}.jsonl                                 one line per company: status, job count
    └── {run_id}.meta.json                             did the run finish
```