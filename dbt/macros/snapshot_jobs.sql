{#
    One row per job: run metadata plus the job itself.
    DuckDB: job is a parsed struct. BigQuery: job is a JSON string.
    Read job fields with job_field(), never directly.
#}

{% macro snapshot_jobs() %}
    {{ return(adapter.dispatch('snapshot_jobs')()) }}
{% endmacro %}

{% macro default__snapshot_jobs() %}
    select
        snap.run_id,
        snap.company                                as company_slug,
        snap.dt,
        {{ to_utc_timestamp('snap.extracted_at') }} as extracted_at,
        unnest(snap.data.jobs)                      as job
    from {{ source('raw', 'snapshots') }} as snap
{% endmacro %}

{% macro bigquery__snapshot_jobs() %}
    select
        json_value(snap.raw, '$.run_id') as run_id,
        json_value(snap.raw, '$.company') as company_slug,
        snap.dt AS dt,
        {{ to_utc_timestamp('json_value(snap.raw, "$.extracted_at")') }} as extracted_at,
        job
    from {{ source('raw', 'snapshots') }} as snap,
         unnest(json_query_array(snap.raw, '$.data.jobs')) as job
{% endmacro %}