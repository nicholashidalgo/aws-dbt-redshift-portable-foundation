-- Business rule: order line quantities must be positive integers.
-- Negative or zero quantities indicate ingestion or upstream OMS bugs.

select
    order_line_id,
    order_id,
    quantity
from {{ ref('fct_order_lines') }}
where quantity <= 0
