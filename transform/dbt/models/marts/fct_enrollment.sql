-- Grain: one row per enrollment.

select
    enrollment_id,
    student_id,
    school_id,
    class_id,
    academic_year,
    enrolled_on,
    withdrawn_on,
    status,
    (status = 'active') as is_active,
    is_orphan_student
from {{ ref('stg_sis__enrollments') }}
