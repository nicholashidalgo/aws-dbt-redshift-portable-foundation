{{ config(materialized='view') }}

select
    variant_id,
    product_id,
    sku,
    size,
    color,
    on_hand_qty,
    status as variant_status
from {{ source('raw', 'product_variants') }}
