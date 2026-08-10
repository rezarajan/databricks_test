{#
  Grain: school x application_year. Rolls fct_application up to the
  school-ops reporting grain, joined to dim_admission_school for
  capacity/utilization + education_district (slicing dimension).

  Status buckets: 4 "key" statuses (admitted/enrolled/pending/unadmitted)
  called out individually per the mission brief's "per-status counts (...a
  few key statuses + other bucket)", plus other_count for the remaining 9
  workflow statuses (enrolled_other, enrolled_rescinded, enrolment_revoked,
  inadmission, pending_amend, rescinded, transfer_cancelled, transfer_denied,
  transfer_requested) -- applications_total always equals the sum of all 5
  buckets (enforced by this model's dbt_utils.expression_is_true test).

  capacity_utilization = used_capacity / max_intake_capacity, from
  dim_admission_school (a school-level snapshot, not year-specific in this
  export -- the same capacity figures apply to every application_year row
  for that school).
#}

with applications as (

    select *
    from {{ ref('fct_application') }}
    where not is_deleted

),

agg as (

    select
        school_id,
        application_year,
        count(*) as applications_total,
        count(distinct child_id) as distinct_children,
        sum(case when status = 'admitted' then 1 else 0 end) as admitted_count,
        sum(case when status = 'enrolled' then 1 else 0 end) as enrolled_count,
        sum(case when status in ('pending', 'pending_amend') then 1 else 0 end) as pending_count,
        sum(case when status = 'unadmitted' then 1 else 0 end) as unadmitted_count,
        sum(
            case
                when status not in ('admitted', 'enrolled', 'pending', 'pending_amend', 'unadmitted')
                then 1
                else 0
            end
        ) as other_status_count
    from applications
    group by school_id, application_year

),

schools as (

    select
        school_id,
        school_name,
        education_district,
        max_intake_capacity,
        used_capacity,
        enrolled_capacity
    from {{ ref('dim_admission_school') }}

)

select
    a.school_id,
    s.school_name,
    s.education_district,
    a.application_year,
    a.applications_total,
    a.distinct_children,
    a.admitted_count,
    a.enrolled_count,
    a.pending_count,
    a.unadmitted_count,
    a.other_status_count,
    s.max_intake_capacity,
    s.used_capacity,
    s.enrolled_capacity,
    case
        when s.max_intake_capacity is null or s.max_intake_capacity = 0 then null
        else cast(s.used_capacity as double) / s.max_intake_capacity
    end as capacity_utilization
from agg a
left join schools s on a.school_id = s.school_id
