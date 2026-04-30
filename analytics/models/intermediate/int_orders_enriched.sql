{{ config(materialized='view') }}

with orders as (
    select * from {{ ref('stg_orders') }}
),
customers as (
    select * from {{ ref('stg_customers') }}
),
channels as (
    select * from {{ ref('stg_channels') }}
)
select
    o.order_id,
    o.customer_id,
    c.region_code,
    c.customer_type,
    c.loyalty_tier,
    o.channel_code,
    ch.channel_name,
    o.order_timestamp,
    o.order_date,
    o.order_status,
    o.is_canceled_flag,
    o.currency_code,
    o.subtotal_amount,
    o.tax_amount,
    o.shipping_amount,
    o.order_total_amount
from orders o
left join customers c on o.customer_id = c.customer_id
left join channels  ch on o.channel_code = ch.channel_code
