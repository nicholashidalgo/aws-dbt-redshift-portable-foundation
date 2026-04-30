{{ config(
    materialized='table',
    indexes=[{'columns': ['order_date']}, {'columns': ['customer_id']}]
) }}

-- Order-grain fact. Includes line aggregates and downstream signals.
-- Redshift portability: replace 'indexes' with sortkey(order_date, customer_id)
-- and distkey(customer_id) — see docs/REDSHIFT_PORTABILITY.md.

with orders as (
    select * from {{ ref('int_orders_enriched') }}
),
lines as (
    select
        order_id,
        sum(quantity)             as total_quantity,
        sum(line_amount)          as total_line_amount,
        sum(discount_amount)      as total_discount_amount,
        sum(net_line_amount)      as total_net_line_amount,
        sum(gross_margin_amount)  as total_gross_margin_amount,
        count(*)                  as line_count
    from {{ ref('int_order_line_items') }}
    group by order_id
),
shipments as (
    select
        order_id,
        max(sla_breach_flag) as any_sla_breach_flag,
        max(case when shipment_status = 'EXCEPTION' then 1 else 0 end) as any_shipment_exception_flag,
        max(actual_delivery_at)  as latest_delivery_at,
        avg(days_in_transit)     as avg_days_in_transit
    from {{ ref('int_shipments_sla') }}
    group by order_id
),
returns as (
    select
        order_id,
        sum(refund_amount) as total_refund_amount,
        count(*)           as return_count
    from {{ ref('stg_returns') }}
    group by order_id
)
select
    o.order_id,
    o.customer_id,
    o.region_code,
    o.customer_type,
    o.loyalty_tier,
    o.channel_code,
    o.channel_name,
    o.order_timestamp,
    o.order_date,
    o.order_status,
    o.is_canceled_flag,
    o.currency_code,
    o.subtotal_amount,
    o.tax_amount,
    o.shipping_amount,
    o.order_total_amount,

    coalesce(l.total_quantity, 0)            as total_quantity,
    coalesce(l.line_count, 0)                as line_count,
    coalesce(l.total_line_amount, 0)         as gross_line_amount,
    coalesce(l.total_discount_amount, 0)     as total_discount_amount,
    coalesce(l.total_net_line_amount, 0)     as net_line_amount,
    coalesce(l.total_gross_margin_amount, 0) as gross_margin_amount,

    coalesce(s.any_sla_breach_flag, 0)            as has_sla_breach,
    coalesce(s.any_shipment_exception_flag, 0)    as has_shipment_exception,
    s.latest_delivery_at,
    s.avg_days_in_transit,

    coalesce(r.return_count, 0)        as return_count,
    coalesce(r.total_refund_amount, 0) as total_refund_amount,
    case when coalesce(r.return_count, 0) > 0 then 1 else 0 end as has_return_flag

from orders o
left join lines     l on o.order_id = l.order_id
left join shipments s on o.order_id = s.order_id
left join returns   r on o.order_id = r.order_id
