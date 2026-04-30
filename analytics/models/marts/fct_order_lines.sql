{{ config(materialized='table') }}

-- Line-grain fact for product-level analytics.
-- Redshift portability: distkey(order_id), sortkey(order_date, brand_id).

select
    li.order_line_id,
    li.order_id,
    li.order_date,
    li.customer_id,
    li.channel_code,
    li.brand_id,
    li.product_id,
    li.variant_id,
    li.sku,
    li.size,
    li.color,
    li.category,
    li.product_name,
    li.quantity,
    li.unit_price_amount,
    li.line_amount,
    li.discount_amount,
    li.net_line_amount,
    li.standard_cogs_amount,
    li.gross_margin_amount,
    case when li.net_line_amount > 0
         then round(li.gross_margin_amount / li.net_line_amount, 4)
         else null end as gross_margin_rate,
    li.line_status
from {{ ref('int_order_line_items') }} li
