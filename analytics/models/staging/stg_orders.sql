{{ config(materialized='view') }}

select
    order_id,
    customer_id,
    channel_code,
    region_code,
    order_timestamp,
    cast(order_timestamp as date)        as order_date,
    order_status,
    currency_code,
    subtotal_amount,
    tax_amount,
    shipping_amount,
    order_total_amount,
    case when order_status = 'CANCELED' then 1 else 0 end as is_canceled_flag
from {{ source('raw', 'orders') }}
