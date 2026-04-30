{{ config(materialized='view') }}

select
    order_line_id,
    order_id,
    variant_id,
    product_id,
    quantity,
    unit_price_amount,
    line_amount,
    discount_amount,
    line_amount - discount_amount as net_line_amount,
    line_status
from {{ source('raw', 'order_lines') }}
