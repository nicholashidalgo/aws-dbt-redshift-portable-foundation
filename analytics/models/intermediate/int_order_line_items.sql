{{ config(materialized='view') }}

with lines as (
    select * from {{ ref('stg_order_lines') }}
),
variants as (
    select * from {{ ref('stg_product_variants') }}
),
products as (
    select * from {{ ref('stg_products') }}
),
orders as (
    select * from {{ ref('stg_orders') }}
)
select
    l.order_line_id,
    l.order_id,
    o.order_date,
    o.customer_id,
    o.channel_code,
    l.variant_id,
    v.sku,
    v.size,
    v.color,
    l.product_id,
    p.brand_id,
    p.category,
    p.product_name,
    l.quantity,
    l.unit_price_amount,
    l.line_amount,
    l.discount_amount,
    l.net_line_amount,
    p.standard_cost_usd * l.quantity                          as standard_cogs_amount,
    l.net_line_amount - (p.standard_cost_usd * l.quantity)    as gross_margin_amount,
    l.line_status
from lines l
left join variants v  on l.variant_id = v.variant_id
left join products p  on l.product_id = p.product_id
left join orders   o  on l.order_id   = o.order_id
