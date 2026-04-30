{{ config(materialized='view') }}

select
    payment_id,
    order_id,
    payment_method,
    amount,
    currency_code,
    captured_at,
    payment_status
from {{ source('raw', 'payments') }}
