{#
    Every location of an Ashby job as ARRAY<STRING>: the primary location plus
    secondaryLocations. The single definition, shared by the location column
    and the content hash, as split_locations is for Greenhouse.

    Wrapped in array(select ... where not null) because BigQuery cannot store
    an array containing NULL, and a job with no primary location would
    otherwise produce one.
#}

{% macro ashby_locations(job) -%}
array(
    select trim(loc)
    from unnest(array_concat(
        [json_value({{ job }}, '$.location')],
        array(
            select json_value(l, '$.location')
            from unnest(json_query_array({{ job }}, '$.secondaryLocations')) as l
        )
    )) as loc
    where loc is not null
)
{%- endmacro %}