{#
    regexp_replace that replaces every match, on both engines.

    pattern:     regex text in RE2 syntax, which both engines use
    replacement: a SQL expression, e.g. "' '" or "chr(10)"
    flags:       any of 'i' (case-insensitive), 's' (. also matches newline)

    DuckDB takes options as a 4th argument ('g' = all matches) and does not
    process backslash escapes in string literals, so '\b' reaches the regex.
    BigQuery replaces all matches by default, takes flags inline as (?is),
    and turns '\b' into a backspace character unless the literal is raw: r'...'.
#}

{% macro regex_replace_all(expr, pattern, replacement, flags='') -%}
    {{ return(adapter.dispatch('regex_replace_all')(expr, pattern, replacement, flags)) }}
{%- endmacro %}

{% macro default__regex_replace_all(expr, pattern, replacement, flags) -%}
regexp_replace({{ expr }}, '{{ pattern }}', {{ replacement }}, 'g{{ flags }}')
{%- endmacro %}

{% macro bigquery__regex_replace_all(expr, pattern, replacement, flags) -%}
regexp_replace({{ expr }}, r'{% if flags %}(?{{ flags }}){% endif %}{{ pattern }}', {{ replacement }})
{%- endmacro %}