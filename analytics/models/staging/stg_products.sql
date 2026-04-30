{{ config(materialized='view') }}

select
    product_id,
    brand_id,
    category,
    product_name,
    list_price_usd,
    standard_cost_usd,
    list_price_usd - standard_cost_usd  as standard_gross_margin_amount,
    case when list_price_usd > 0
         then round((list_price_usd - standard_cost_usd) / list_price_usd, 4)
         else null end                  as standard_gross_margin_rate,
    status as product_status,
    launched_date
from {{ source('raw', 'products') }}
