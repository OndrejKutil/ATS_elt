{{ config(materialized='view') }}

-- One row per (run_id, company_slug, job_id) across every ATS. Each source is
-- parsed and mapped to identical columns in its own model; this view is the
-- single place downstream models read snapshots from, so adding a source means
-- adding one model and one UNION ALL, and nothing downstream changes.

SELECT * FROM {{ ref('stg_greenhouse__job_snapshots') }}
UNION ALL
SELECT * FROM {{ ref('stg_ashby__job_snapshots') }}