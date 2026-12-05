-- marts_job_skills
--
-- One row per posting per skill it mentions: the bridge between postings and
-- the skills seed. Postings that mention no tracked skill have no rows here, so
-- shares must use marts_job_postings for the denominator, never this table.
--
-- "Mentions" means the pattern matches anywhere in the cleaned text, including
-- nice-to-haves and the company's own stack description. It measures what
-- postings talk about, not what they strictly require.

{{ config(materialized='table') }}

SELECT
    p.job_id,
    p.company_slug,
    p.role,
    cs.skill,
    cs.category,
    p.first_seen,
    p.last_seen,
    p.is_closed
FROM {{ ref('marts_job_postings') }} AS p
INNER JOIN {{ ref('int_content_skills') }} AS cs
    ON p.content_hash = cs.content_hash