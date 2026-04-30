{{ config(materialized='view') }}

select
    brand_id,
    brand_name,
    brand_description,
    status as brand_status
from {{ source('raw', 'brands') }}
