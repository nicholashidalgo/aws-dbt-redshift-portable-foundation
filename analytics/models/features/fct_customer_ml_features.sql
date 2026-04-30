{{ config(
    materialized='table',
    indexes=[{'columns': ['customer_id']}]
) }}

-- Current-period customer feature snapshot.
-- One row per customer_id at feature_snapshot_date (today).
--
-- INTENDED USE: batch scoring (churn risk, LTV, segmentation) against the
-- current customer population, and operational customer monitoring.
-- NOT for training historical models — use fct_order_ml_features, which
-- computes all signals point-in-time as of each order_date.
--
-- To preserve history: change materialized='incremental' with
--   unique_key=['customer_id','feature_snapshot_date']
-- and use incremental_strategy='merge' on Redshift.
--
-- Redshift portability: distkey(customer_id), sortkey(feature_snapshot_date).

with snap as (
    select current_date as feature_snapshot_date
),
orders as (
    select * from {{ ref('fct_orders') }}
),
lines as (
    select * from {{ ref('fct_order_lines') }}
),
shipments as (
    select * from {{ ref('fct_shipments') }}
),
returns as (
    select * from {{ ref('stg_returns') }}
),

-- Customer recency / frequency / monetary
rfm as (
    select
        o.customer_id,
        max(o.order_date)                                                as last_order_date,
        count(distinct o.order_id)                                       as orders_lifetime,
        count(distinct case when o.order_date >= current_date - interval '30 day'
                            then o.order_id end)                         as orders_30d,
        count(distinct case when o.order_date >= current_date - interval '90 day'
                            then o.order_id end)                         as orders_90d,
        avg(o.order_total_amount)                                        as avg_order_value,
        sum(o.order_total_amount)                                        as lifetime_revenue,
        sum(o.gross_margin_amount)                                       as lifetime_gross_margin
    from orders o
    where o.is_canceled_flag = 0
    group by o.customer_id
),

-- Return rate
rt as (
    select
        o.customer_id,
        count(distinct r.return_id)::numeric
            / nullif(count(distinct o.order_id), 0)::numeric             as return_rate,
        count(distinct r.return_id)                                      as returns_lifetime
    from orders o
    left join returns r on o.order_id = r.order_id
    group by o.customer_id
),

-- Late shipment exposure
ship as (
    select
        o.customer_id,
        sum(coalesce(s.sla_breach_flag, 0))::numeric
            / nullif(count(distinct s.shipment_id), 0)::numeric          as late_shipment_rate
    from orders o
    left join shipments s on o.order_id = s.order_id
    group by o.customer_id
),

-- Channel mix (DTC web vs app vs retail as shares of non-canceled orders)
chan as (
    select
        customer_id,
        sum(case when channel_code = 'DTC_WEB'    then 1 else 0 end)::numeric
            / nullif(count(*), 0)::numeric                               as dtc_web_share,
        sum(case when channel_code = 'DTC_APP'    then 1 else 0 end)::numeric
            / nullif(count(*), 0)::numeric                               as dtc_app_share,
        sum(case when channel_code = 'DTC_RETAIL' then 1 else 0 end)::numeric
            / nullif(count(*), 0)::numeric                               as dtc_retail_share
    from orders
    where is_canceled_flag = 0
    group by customer_id
)

select
    c.customer_id,
    s.feature_snapshot_date,
    coalesce(rfm.orders_30d, 0)                                          as order_frequency_30d,
    coalesce(rfm.orders_90d, 0)                                          as order_frequency_90d,
    coalesce(rfm.orders_lifetime, 0)                                     as order_frequency_lifetime,
    coalesce(rfm.avg_order_value, 0)                                     as avg_order_value,
    coalesce(rfm.lifetime_revenue, 0)                                    as lifetime_revenue,
    coalesce(rfm.lifetime_gross_margin, 0)                               as lifetime_gross_margin,
    case when rfm.lifetime_revenue > 0
         then round(rfm.lifetime_gross_margin / rfm.lifetime_revenue, 4)
         else 0 end                                                      as gross_margin_rate,
    coalesce(round(rt.return_rate, 4), 0)                                as return_rate,
    coalesce(round(ship.late_shipment_rate, 4), 0)                       as late_shipment_rate,
    coalesce(round(chan.dtc_web_share, 4), 0)                            as channel_mix_dtc_web,
    coalesce(round(chan.dtc_app_share, 4), 0)                            as channel_mix_dtc_app,
    coalesce(round(chan.dtc_retail_share, 4), 0)                         as channel_mix_dtc_retail,
    case when rfm.last_order_date is not null
         then (current_date - rfm.last_order_date)::int
         else null end                                                   as days_since_last_order,

    -- Separate risk signals (previously collapsed into a single risk_flag).
    -- is_new_customer_flag:  never placed an order (no history yet).
    case when rfm.last_order_date is null then 1 else 0 end              as is_new_customer_flag,
    -- is_dormant_flag:       no order in the last 180 days (and has prior history).
    case when rfm.last_order_date is not null
              and (current_date - rfm.last_order_date) > 180
         then 1 else 0 end                                               as is_dormant_flag,
    -- is_high_returner_flag: lifetime return rate exceeds 30%.
    case when coalesce(rt.return_rate, 0) > 0.30 then 1 else 0 end      as is_high_returner_flag,

    c.region_code,
    c.loyalty_tier
from {{ ref('dim_customers') }} c
cross join snap s
left join rfm  on c.customer_id = rfm.customer_id
left join rt   on c.customer_id = rt.customer_id
left join ship on c.customer_id = ship.customer_id
left join chan on c.customer_id = chan.customer_id
