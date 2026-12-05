{{
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key='content_hash',
    )
}}

-- One row per distinct content_hash for Ashby postings. Same grain and columns
-- as stg_greenhouse__job_content.
--
-- content is descriptionPlain: Ashby already supplies clean text, so there is
-- no HTML to strip (content_format = 'plain').
-- departments holds Ashby's department and team, sorted; Ashby has no
-- separate concept of offices, so offices is an empty array.

WITH unnested AS (

    SELECT
        snap.dt,
        job
    FROM {{ source('raw', 'snapshots') }} AS snap,
        unnest(json_query_array(snap.raw, '$.data.jobs')) AS job
    WHERE json_value(snap.raw, '$.ats') = 'ashby'

    {% if is_incremental() %}
    AND snap.dt >= {{ incremental_watermark('first_seen_dt') }}
    {% endif %}

),

hashed AS (

    SELECT
        {{ ashby_content_hash('job') }}            AS content_hash,
        dt                                         AS first_seen_dt,
        json_value(job, '$.descriptionPlain')      AS content,
        array(
            SELECT DISTINCT x
            FROM unnest([json_value(job, '$.department'), json_value(job, '$.team')]) AS x
            WHERE x IS NOT NULL
            ORDER BY x
        )                                          AS departments
    FROM unnested

)

SELECT
    content_hash,
    'plain'                AS content_format,
    min(first_seen_dt)     AS first_seen_dt,
    min(content)           AS content,
    any_value(departments) AS departments,
    ARRAY<STRING>[]        AS offices
FROM hashed
{% if is_incremental() %}
WHERE content_hash NOT IN (SELECT content_hash FROM {{ this }})
{% endif %}
GROUP BY content_hash