{{
    config(
        materialized='incremental',
        incremental_strategy='insert_overwrite',
        partition_by={'field': 'dt', 'data_type': 'date'},
    )
}}

-- One row per (run_id, company_slug, job_id) for Ashby boards. Same columns,
-- same grain and same meaning as stg_greenhouse__job_snapshots, mapped from
-- Ashby's field names. See that model for why the body is not stored here.
--
-- Mapping decisions:
--   job_id        Ashby's UUID, as-is.
--   company_name  Ashby jobs carry no company name; null, the slug identifies it.
--   language      not provided; null.
--   location      primary + secondary locations, as an array (ashby_locations).
--   country       from the structured postal address -- Ashby has it, Greenhouse does not.
--   updated_at    not provided; null.
--   first_published  publishedAt.

WITH unnested AS (

    SELECT
        json_value(snap.raw, '$.run_id')                  AS run_id,
        json_value(snap.raw, '$.company')                 AS company_slug,
        snap.dt,
        timestamp(json_value(snap.raw, '$.extracted_at')) AS extracted_at,
        job
    FROM {{ source('raw', 'snapshots') }} AS snap,
        unnest(json_query_array(snap.raw, '$.data.jobs')) AS job
    WHERE json_value(snap.raw, '$.ats') = 'ashby'

    {% if is_incremental() %}
    -- See stg_greenhouse__job_snapshots: dt literal, for partition pruning.
    AND snap.dt >= {{ incremental_watermark('dt') }}
    {% endif %}

)

SELECT
    'ashby'                                                   AS ats,
    run_id,
    company_slug,
    dt,
    extracted_at,
    cast(null AS string)                                      AS company_name,
    json_value(job, '$.jobUrl')                               AS absolute_url,
    json_value(job, '$.employmentType')                       AS employment,
    cast(null AS string)                                      AS language,
    json_value(job, '$.id')                                   AS job_id,
    -- Ashby titles carry stray leading/trailing spaces.
    trim(json_value(job, '$.title'))                          AS title,
    {{ ashby_locations('job') }}                              AS location,
    json_value(job, '$.address.postalAddress.addressCountry') AS country,
    cast(null AS timestamp)                                   AS updated_at,
    timestamp(json_value(job, '$.publishedAt'))               AS first_published,
    {{ ashby_content_hash('job') }}                           AS content_hash
FROM unnested