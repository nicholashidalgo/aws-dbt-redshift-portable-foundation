{{ config(materialized='view') }}

with shipments as (
    select * from {{ ref('stg_shipments') }}
),
orders as (
    select * from {{ ref('stg_orders') }}
)
select
    s.shipment_id,
    s.order_id,
    o.channel_code,
    o.region_code,
    o.customer_id,
    s.carrier,
    s.shipped_at,
    s.promised_delivery_at,
    s.actual_delivery_at,
    s.shipment_status,
    s.sla_breach_flag,
    s.days_in_transit,
    case when s.actual_delivery_at is not null
              and s.actual_delivery_at <= s.promised_delivery_at
         then 1 else 0 end as on_time_flag
from shipments s
left join orders o on s.order_id = o.order_id
