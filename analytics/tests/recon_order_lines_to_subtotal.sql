-- Financial reconciliation: per-order, the sum of net_line_amount across
-- order_lines must match the order subtotal_amount within $0.50 tolerance
-- (allowing for rounding differences).
--
-- This is the kind of check that catches:
--   - dropped lines during ingestion
--   - silent currency conversion errors
--   - discount logic regressions

with line_totals as (
    select
        order_id,
        sum(net_line_amount) as sum_net_line_amount
    from {{ ref('fct_order_lines') }}
    group by order_id
),
order_subtotals as (
    select
        order_id,
        subtotal_amount
    from {{ ref('fct_orders') }}
)
select
    o.order_id,
    o.subtotal_amount       as order_subtotal,
    l.sum_net_line_amount   as line_sum,
    abs(o.subtotal_amount - l.sum_net_line_amount) as variance
from order_subtotals o
join line_totals l on o.order_id = l.order_id
where abs(o.subtotal_amount - l.sum_net_line_amount) > 0.50
