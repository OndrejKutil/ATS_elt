{{
    config(
        materialized='incremental',
        incremental_strategy=('insert_overwrite' if target.type == 'bigquery' else 'delete+insert'),
        unique_key='dt',
        partition_by=({'field': 'dt', 'data_type': 'date'} if target.type == 'bigquery' else none),
    )
}}

-- One row per (run_id, company_slug, job_id): a posting as it appeared on a
-- company's board in one extraction run.
--
-- The job body is deliberately not stored here. At ~15k postings per run and a
-- ~40 day average lifetime, the same content HTML would be rewritten ~40 times
-- per posting. Instead this model carries content_hash, and the body lives once
-- per distinct hash in stg_job_content.

WITH unnested AS (

    {{ snapshot_jobs() }}

    {% if is_incremental() %}
    -- Filter on dt, not on extracted_at: dt is a Hive partition column, so
    -- DuckDB skips whole directories without opening the files inside them.
    -- An equivalent timestamp filter would still read every file to evaluate.
    WHERE snap.dt >= (SELECT max(dt) FROM {{ this }})
    {% endif %}

)

SELECT
    run_id,
    company_slug,
    dt,
    extracted_at,
    {{ job_field('company_name') }} AS company_name,
    {{ job_field('absolute_url') }} AS absolute_url,
    {{ job_field('employment') }} AS employment,
    {{ job_field('language') }} AS language,
    cast({{ job_field('id') }} AS {{ dbt.type_bigint() }}) AS job_id,
    {{ job_field('title') }} AS title,
    -- location.name can pack several locations into one string; split on the
    -- delimiters so downstream can unnest rather than pattern-match.
    {{ split_locations(job_field('location.name')) }} AS location,
    {{ to_utc_timestamp(job_field('updated_at')) }}      AS updated_at,
    {{ to_utc_timestamp(job_field('first_published')) }} AS first_published,
    {{ job_content_hash('job') }}            AS content_hash
FROM unnested
