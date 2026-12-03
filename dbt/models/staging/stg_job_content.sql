{{
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key='content_hash',
    )
}}

-- One row per distinct content_hash: the posting body, stored once no matter
-- how many runs observed it. This is where the ~40x duplication of the body is
-- collapsed -- stg_job_snapshots keeps only the hash.
--
-- Insert-only: a hash's body is by definition identical every time it is seen,
-- so an existing row is never updated. The NOT IN filter below means the merge
-- only ever inserts. first_seen_dt is the partition the hash was first observed
-- in, and doubles as the incremental watermark.

WITH unnested AS (

    SELECT
        snap.dt,
        job
    FROM {{ source('raw', 'snapshots') }} AS snap,
        unnest(json_query_array(snap.raw, '$.data.jobs')) AS job

    {% if is_incremental() %}
    -- Filter on dt, not on extracted_at: dt is the Hive partition column of
    -- the external table, so BigQuery can skip whole GCS prefixes. The
    -- watermark is inlined as a literal: a subquery would disable pruning.
    WHERE snap.dt >= {{ incremental_watermark('first_seen_dt') }}
    {% endif %}

),

hashed AS (

    SELECT
        {{ job_content_hash('job') }}         AS content_hash,
        dt                                    AS first_seen_dt,
        json_value(job, '$.content')          AS content,
        -- Same macro the hash uses: rows sharing a hash hold identical arrays.
        {{ sorted_names('job', 'departments') }} AS departments,
        {{ sorted_names('job', 'offices') }}     AS offices
    FROM unnested

)

SELECT
    content_hash,
    min(first_seen_dt)     AS first_seen_dt,
    -- The hash collapses whitespace, so bodies in a group can differ in
    -- whitespace alone; min() picks one deterministically rather than
    -- arbitrarily. departments/offices are identical within a group.
    min(content)           AS content,
    any_value(departments) AS departments,
    any_value(offices)     AS offices
FROM hashed
{% if is_incremental() %}
WHERE content_hash NOT IN (SELECT content_hash FROM {{ this }})
{% endif %}
GROUP BY content_hash
