-- int_content_skills
--
-- One row per distinct posting text per skill it mentions. Skills depend only
-- on the text, so they are matched once per content_hash here, and both marts
-- read from this model instead of matching the regexes themselves.

{{ config(materialized='table') }}

SELECT
    c.content_hash,
    s.skill,
    s.category
FROM {{ ref('int_job_content') }} AS c
INNER JOIN {{ ref('skills') }} AS s
    ON regexp_contains(lower(c.content_text), s.pattern)