{#
  Single definition point for governed metric math (analytics-engineer
  standard: "no metric math in dashboards"). Every mart that reports
  attendance_rate, chronic_absentee_rate, assessment_participation_rate, or
  avg_assessment_pct calls these macros rather than re-deriving the formula,
  so `mart_metrics_attendance_school`, `mart_metrics_attendance_district`, and
  `mart_metrics_overall` are guaranteed to agree with `mart_student_participation`
  and with the semantic-layer metric definitions in
  models/semantics/metrics.yml.
#}

{#
  present_count follows the is_present business rule defined in
  stg_sis__attendance_events (status_code = 'P' or 'L' -- a late arrival
  still means the student was physically at school), NOT a literal
  status_code = 'P' count, so it always takes the already-flagged
  `is_present` boolean column rather than re-deriving from status_code.
#}
{% macro metric_present_count(is_present_expr) -%}
    sum(case when {{ is_present_expr }} then 1 else 0 end)
{%- endmacro %}

{# absent_count = unexcused absence only (status_code = 'A'); excused
   absences ('E') are tracked separately and are not counted here. #}
{% macro metric_absent_count(status_code_expr) -%}
    sum(case when {{ status_code_expr }} = 'A' then 1 else 0 end)
{%- endmacro %}

{#
  attendance_rate = present-or-late records / all valid, non-orphan,
  non-duplicate recorded attendance events (the fct_attendance grain).
  present_expr/denominator_expr may be raw column refs (row grain) or
  sum(...) expressions (already-aggregated grain) -- callers decide.
#}
{% macro metric_attendance_rate(present_expr, denominator_expr) -%}
    case when {{ denominator_expr }} > 0
         then cast({{ present_expr }} as double) / {{ denominator_expr }}
         else null end
{%- endmacro %}

{# A student is chronically absent when their year-to-date attendance_rate
   falls below the configured threshold (default 0.9 / 90%). #}
{% macro metric_is_chronic_absentee(attendance_rate_expr, threshold=none) -%}
    {%- set threshold_value = threshold if threshold is not none else var('chronic_absenteeism_threshold') -%}
    case when {{ attendance_rate_expr }} is not null and {{ attendance_rate_expr }} < {{ threshold_value }}
         then true else false end
{%- endmacro %}

{# chronic_absentee_rate = share of enrolled students below the threshold. #}
{% macro metric_chronic_absentee_rate(chronic_count_expr, enrolled_count_expr) -%}
    case when {{ enrolled_count_expr }} > 0
         then cast({{ chronic_count_expr }} as double) / {{ enrolled_count_expr }}
         else null end
{%- endmacro %}

{# assessment_participation_rate = sat / registered. NULL score = registered
   but did not sit (source-schema.sql: "NULL = registered but did not sit"). #}
{% macro metric_assessment_participation_rate(participated_expr, registered_expr) -%}
    case when {{ registered_expr }} > 0
         then cast({{ participated_expr }} as double) / {{ registered_expr }}
         else null end
{%- endmacro %}

{# average_assessment_result, expressed as a percentage of each assessment's
   max_score so scores on different scales are comparable. #}
{% macro metric_assessment_pct(score_expr, max_score_expr) -%}
    case when {{ score_expr }} is not null and {{ max_score_expr }} > 0
         then cast({{ score_expr }} as double) / {{ max_score_expr }}
         else null end
{%- endmacro %}
