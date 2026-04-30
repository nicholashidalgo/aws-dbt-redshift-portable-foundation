{{ config(materialized='table') }}

-- Customer dimension. Redshift portability: distkey(customer_id), sortkey(region_code).

select
    c.customer_id,
    c.full_name,
    c.email,
    c.region_code,
    r.region_name,
    c.customer_type,
    c.signup_date,
    c.loyalty_tier
from {{ ref('stg_customers') }} c
left join {{ ref('stg_regions') }} r on c.region_code = r.region_code
