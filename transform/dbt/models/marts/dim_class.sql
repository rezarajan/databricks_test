select
    class_id,
    school_id,
    academic_year,
    grade_level,
    class_name
from {{ ref('stg_sis__classes') }}
