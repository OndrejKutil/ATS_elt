{#
    regexp_replace with the pattern as a raw string and flags inlined.

    pattern:     regex text in RE2 syntax
    replacement: a SQL expression, e.g. "' '" or "chr(10)"
    flags:       any of 'i' (case-insensitive), 's' (. also matches newline)

    BigQuery replaces every match by default and takes flags inline as (?is).
    The literal is raw (r'...') because a plain BigQuery string turns '\b'
    into a backspace character before the regex engine ever sees it.
#}

{% macro regex_replace_all(expr, pattern, replacement, flags='') -%}
regexp_replace({{ expr }}, r'{% if flags %}(?{{ flags }}){% endif %}{{ pattern }}', {{ replacement }})
{%- endmacro %}
