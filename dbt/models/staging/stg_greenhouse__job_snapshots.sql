{{
    config(
        materialized='incremental',
        incremental_strategy='insert_overwrite',
        partition_by={'field': 'dt', 'data_type': 'date'},
    )
}}

-- One row per (run_id, company_slug, job_id) for Greenhouse boards: a posting
-- as it appeared on a company's board in one extraction run.
--
-- The job body is deliberately not stored here. At ~15k postings per run and a
-- ~40 day average lifetime, the same content HTML would be rewritten ~40 times
-- per posting. Instead this model carries content_hash, and the body lives once
-- per distinct hash in stg_greenhouse__job_content.
--
-- Each raw row is one whole snapshot file as a JSON string; job is one element
-- of its data.jobs array, still a JSON string, read with json_value().
--
-- Snapshots written before the extractor recorded "ats" have no such field;
-- they are all Greenhouse, hence the coalesce.

WITH unnested AS (

    SELECT
        json_value(snap.raw, '$.run_id')                  AS run_id,
        json_value(snap.raw, '$.company')                 AS company_slug,
        snap.dt,
        timestamp(json_value(snap.raw, '$.extracted_at')) AS extracted_at,
        job
    FROM {{ source('raw', 'snapshots') }} AS snap,
        unnest(json_query_array(snap.raw, '$.data.jobs')) AS job
    WHERE coalesce(json_value(snap.raw, '$.ats'), 'greenhouse') = 'greenhouse'

    {% if is_incremental() %}
    -- Filter on dt, not on extracted_at: dt is the Hive partition column of
    -- the external table, so BigQuery can skip whole GCS prefixes instead of
    -- reading every file to evaluate a timestamp. The watermark is inlined as
    -- a literal: a subquery here would disable pruning on the external table.
    AND snap.dt >= {{ incremental_watermark('dt') }}
    {% endif %}

)

SELECT
    'greenhouse'                                   AS ats,
    run_id,
    company_slug,
    dt,
    extracted_at,
    json_value(job, '$.company_name')              AS company_name,
    json_value(job, '$.absolute_url')              AS absolute_url,
    json_value(job, '$.employment')                AS employment,
    json_value(job, '$.language')                  AS language,
    -- STRING, not INT64: Greenhouse ids are numbers, Ashby ids are UUIDs, and
    -- the unioned column has to hold both.
    json_value(job, '$.id')                        AS job_id,
    json_value(job, '$.title')                     AS title,
    -- location.name can pack several locations into one string; split on the
    -- delimiters so downstream can unnest rather than pattern-match.
    {{ split_locations("json_value(job, '$.location.name')") }} AS location,
    -- Greenhouse has no structured country; only free-text location.
    cast(null AS string)                           AS country,
    timestamp(json_value(job, '$.updated_at'))      AS updated_at,
    timestamp(json_value(job, '$.first_published')) AS first_published,
    {{ job_content_hash('job') }}                  AS content_hash
FROM unnested