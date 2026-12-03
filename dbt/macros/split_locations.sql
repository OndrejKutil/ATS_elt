{#
    location.name is free text that can pack several locations into one string,
    separated by "|" or ";" (up to 27 of them in the current archive, in ~13%
    of postings). This is the single definition of how that string is split, so
    the column and the content hash can never disagree about it.

    Returns ARRAY<STRING> in source order. Callers that need order-independence
    -- the content hash -- sort it themselves.
#}

{% macro split_locations(expr) -%}
split(regexp_replace(trim({{ expr }}), r'\s*[|;]\s*', ';'), ';')
{%- endmacro %}
