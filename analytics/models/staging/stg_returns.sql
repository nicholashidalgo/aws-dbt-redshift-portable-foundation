{{ config(materialized='view') }}

select
    return_id,
    order_id,
    return_timestamp,
    cast(return_timestamp as date) as return_date,
    return_reason,
    refund_amount,
    currency_code,
    return_status
from {{ source('raw', 'returns') }}
