{{ config(materialized='table') }}

-- Product dimension joined to brand. Redshift portability: distkey(product_id), sortkey(brand_id).

select
    p.product_id,
    p.brand_id,
    b.brand_name,
    p.category,
    p.product_name,
    p.list_price_usd,
    p.standard_cost_usd,
    p.standard_gross_margin_amount,
    p.standard_gross_margin_rate,
    p.product_status,
    p.launched_date
from {{ ref('stg_products') }} p
left join {{ ref('stg_brands') }} b on p.brand_id = b.brand_id
