-- Business rule: refund amount per order cannot exceed the original order total.
-- Catches refund duplication or COPY-paste defects in returns data.

with refunds_per_order as (
    select
        order_id,
        sum(refund_amount) as total_refund
    from {{ ref('stg_returns') }}
    group by order_id
)
select
    o.order_id,
    o.order_total_amount,
    r.total_refund,
    r.total_refund - o.order_total_amount as overpayment
from refunds_per_order r
join {{ ref('fct_orders') }} o on r.order_id = o.order_id
where r.total_refund > o.order_total_amount + 0.01
