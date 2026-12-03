{#
    Parse an ISO-8601 string with offset as an absolute instant.
    DuckDB calls that TIMESTAMPTZ; BigQuery's TIMESTAMP is already UTC.
#}

{% macro to_utc_timestamp(expr) %}
    {{ return(adapter.dispatch('to_utc_timestamp')(expr)) }}
{% endmacro %}

{% macro default__to_utc_timestamp(expr) %}
    cast({{ expr }} as timestamptz)
{% endmacro %}

{% macro bigquery__to_utc_timestamp(expr) %}
    timestamp({{ expr }})
{% endmacro %}