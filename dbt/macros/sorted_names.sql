{#
    The "name" of every object in a JSON array field of a job, sorted, as
    ARRAY<STRING>. Used for departments and offices, by both the content hash
    and stg_job_content, so the stored arrays are exactly what was hashed.

    Sorted so that the API reordering a list is not a content change. Missing
    names are dropped: BigQuery cannot store an array with a NULL element, and
    array_to_string() in the hash skips NULLs anyway.

    job:   a JSON string expression holding one job
    field: the array field, e.g. 'departments'
#}

{% macro sorted_names(job, field) -%}
array(
    select json_value(x, '$.name')
    from unnest(json_query_array({{ job }}, '$.{{ field }}')) as x
    where json_value(x, '$.name') is not null
    order by 1
)
{%- endmacro %}
