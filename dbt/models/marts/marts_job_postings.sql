{{ config(materialized='table') }}

WITH attributes_at_last_seen AS (

    SELECT
        job_id,
        company_slug,
        company_name,
        absolute_url,
        employment,
        language,
        title,
        location,
        content_hash,
        first_published
    FROM {{ ref('stg_job_snapshots') }}
    WHERE TRUE  -- BigQuery has historically rejected QUALIFY without a WHERE/GROUP BY/HAVING
    QUALIFY row_number() OVER (
        PARTITION BY job_id, company_slug
        ORDER BY dt DESC, extracted_at DESC
    ) = 1

),

role_match AS (
    SELECT
        p.job_id,
        p.company_slug,
        r.role
    FROM attributes_at_last_seen AS p
    INNER JOIN {{ ref('roles') }} AS r
        ON regexp_contains(lower(p.title), r.pattern)
    WHERE TRUE
    QUALIFY row_number() OVER (
        PARTITION BY p.job_id, p.company_slug
        ORDER BY r.priority
    ) = 1
),

skills_array AS (

    SELECT
        content_hash,
        array_agg(skill ORDER BY skill) AS skills
    FROM {{ ref('int_content_skills') }}
    GROUP BY content_hash

)

SELECT
    l.job_id,
    l.company_slug,
    p.company_name,
    p.title,
    p.absolute_url,
    p.employment,
    coalesce(rm.role, 'other') AS role,
    coalesce(sa.skills, []) AS skills,
    p.language,
    p.location,
    p.first_published,
    c.departments,
    c.offices,
    c.content_text,
    c.content_word_count,
    l.first_seen,
    l.last_seen,
    l.is_closed,
    date_diff(l.last_seen, l.first_seen, DAY) + 1 AS days_observed,
    p.content_hash,

    current_timestamp() AS dbt_updated_at

FROM {{ ref('int_job_lifecycle') }} AS l
INNER JOIN attributes_at_last_seen AS p
    ON  l.job_id       = p.job_id
    AND l.company_slug = p.company_slug
LEFT JOIN {{ ref('int_job_content') }} AS c
    ON p.content_hash = c.content_hash
LEFT JOIN role_match AS rm
    ON  l.job_id       = rm.job_id
    AND l.company_slug = rm.company_slug
LEFT JOIN skills_array AS sa
    ON p.content_hash = sa.content_hash
