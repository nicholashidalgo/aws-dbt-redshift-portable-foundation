{{ config(materialized='table') }}

-- Shipment-grain fact aligned to fulfillment SLA monitoring.
-- Redshift portability: distkey(order_id), sortkey(shipped_at, carrier).

select
    s.shipment_id,
    s.order_id,
    s.customer_id,
    s.region_code,
    s.channel_code,
    s.carrier,
    s.shipped_at,
    s.promised_delivery_at,
    s.actual_delivery_at,
    s.shipment_status,
    s.sla_breach_flag,
    s.on_time_flag,
    s.days_in_transit
from {{ ref('int_shipments_sla') }} s
