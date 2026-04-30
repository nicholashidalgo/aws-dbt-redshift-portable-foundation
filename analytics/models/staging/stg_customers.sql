{{ config(materialized='view') }}

select
    customer_id,
    full_name,
    lower(email)        as email,
    region_code,
    customer_type,
    signup_date,
    coalesce(loyalty_tier, 'NONE') as loyalty_tier
from {{ source('raw', 'customers') }}
