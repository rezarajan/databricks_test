{#
  Override dbt's default schema-naming behaviour. By default dbt concatenates
  the target schema and a model's custom `schema` config (e.g. `silver_gold`).
  Every model in this project sets an explicit custom schema (silver/gold/dq)
  that must be used verbatim regardless of the connection's default schema, so
  layers land in the correct Trino/Iceberg schema no matter what `target.schema`
  is set to.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}
        {{ default_schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
