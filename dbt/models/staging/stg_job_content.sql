{{ config(materialized='view') }}

-- One row per distinct content_hash across every ATS. See stg_job_snapshots
-- for the pattern; content_format says how int_job_content turns content
-- into text.

SELECT * FROM {{ ref('stg_greenhouse__job_content') }}
UNION ALL
SELECT * FROM {{ ref('stg_ashby__job_content') }}