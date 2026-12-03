-- int_job_lifecycle
--
-- first_seen / last_seen per posting, and whether it has closed.
--
-- Closure cannot be read off the snapshots alone: a posting missing from a run
-- might have been withdrawn, or the fetch for that company might simply have
-- failed. So is_closed asks the run log whether a *later* run actually
-- observed this company's board -- status 'ok' or 'ok_empty' (an empty board
-- is a real observation; a 'failed' fetch is not).

{{ config(materialized='table') }}

WITH lifecycle AS (

    SELECT
        job_id,
        any_value(company_slug) AS company_slug,
        min(dt)                 AS first_seen,
        max(dt)                 AS last_seen
    FROM {{ ref('stg_job_snapshots') }}
    GROUP BY job_id

),

-- The most recent UTC date on which each company's board was really observed.
last_observed AS (

    SELECT
        company_slug,
        max(date(run_started_at, 'UTC')) AS last_observed_dt
    FROM {{ ref('stg_run_log') }}
    WHERE status IN ('ok', 'ok_empty')
    GROUP BY company_slug

)

SELECT
    l.job_id,
    l.company_slug,
    l.first_seen,
    l.last_seen,
    coalesce(o.last_observed_dt > l.last_seen, false) AS is_closed
FROM lifecycle AS l
LEFT JOIN last_observed AS o
    ON l.company_slug = o.company_slug
