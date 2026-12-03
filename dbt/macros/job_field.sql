

{% macro job_field(field_name) %}
    {{ return(adapter.dispatch('job_field')(field_name)) }}
{% endmacro %}

{% macro default__job_field(field_name) %}
    job.{{ field_name }}
{% endmacro %}

{% macro bigquery__job_field(field_name) %}
    json_value(job, '$.{{ field_name }}')
{% endmacro %}