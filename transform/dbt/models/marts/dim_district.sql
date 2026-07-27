select
    district_id,
    district_code,
    district_name,
    region
from {{ ref('stg_sis__districts') }}
