{#
  Returns max(<column>) of the current model as a quoted DATE literal, for use
  in an incremental filter against the external snapshots table.

  Why not just `WHERE dt >= (SELECT max(dt) FROM {{ this }})`: on a
  Hive-partitioned external table BigQuery only prunes GCS prefixes when the
  partition filter is a constant known at planning time. A subquery is not, so
  every run would read every snapshot file and eventually blow through
  maximum_bytes_billed. Querying the watermark first and inlining it as a
  literal keeps the pruning.

  Falls back to `fallback` (a DATE literal) when the table is empty.
#}
{% macro incremental_watermark(column, fallback="date '1970-01-01'") %}
    {%- if execute -%}
        {%- set result = run_query("SELECT max(" ~ column ~ ") FROM " ~ this) -%}
        {%- set value = result.columns[0].values()[0] -%}
        {%- if value is none -%}
            {{ return(fallback) }}
        {%- else -%}
            {{ return("date '" ~ value ~ "'") }}
        {%- endif -%}
    {%- else -%}
        {{ return(fallback) }}
    {%- endif -%}
{% endmacro %}
