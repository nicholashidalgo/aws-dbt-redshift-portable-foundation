{{ config(materialized='view') }}

select
    shipment_id,
    order_id,
    carrier,
    shipped_at,
    promised_delivery_at,
    actual_delivery_at,
    shipment_status,
    sla_breach_flag,
    -- Redshift: replace with datediff('day', shipped_at, actual_delivery_at)
    -- See docs/REDSHIFT_PORTABILITY.md § 5 — timestamp subtraction.
    case when actual_delivery_at is not null
         then extract(epoch from (actual_delivery_at - shipped_at)) / 86400.0
         else null end as days_in_transit
from {{ source('raw', 'shipments') }}
