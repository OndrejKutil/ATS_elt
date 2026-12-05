{#
    What "the same posting content" means for an Ashby job. Same principle as
    job_content_hash (Greenhouse): an explicit allowlist in a fixed order,
    whitespace collapsed, lists sorted.

    Uses descriptionPlain, not descriptionHtml: Ashby supplies a clean text
    version, so there is no markup to normalise and no escaping to undo.
    Ashby has department and team instead of departments and offices.
#}

{% macro ashby_content_hash(job) -%}
to_hex(md5(array_to_string([
    coalesce(trim(json_value({{ job }}, '$.title')), ''),
    coalesce(regexp_replace(trim(json_value({{ job }}, '$.descriptionPlain')), r'\s+', ' '), ''),
    coalesce(array_to_string(array(
        select x from unnest({{ ashby_locations(job) }}) as x order by x
    ), ','), ''),
    coalesce(json_value({{ job }}, '$.department'), ''),
    coalesce(json_value({{ job }}, '$.team'), ''),
    coalesce(json_value({{ job }}, '$.jobUrl'), '')
], '||')))
{%- endmacro %}