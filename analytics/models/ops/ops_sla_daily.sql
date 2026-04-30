{{ config(materialized='table') }}

-- Daily SLA summary by carrier and channel.
-- Feeds an SLA monitoring dashboard or a CloudWatch-style metric stream.
-- Redshift portability: distkey(ship_date), sortkey(carrier).

with shipments as (
    select * from {{ ref('fct_shipments') }}
)
select
    cast(shipped_at as date)               as ship_date,
    carrier,
    channel_code,
    count(*)                               as shipments_total,
    sum(sla_breach_flag)                   as shipments_breached,
    sum(on_time_flag)                      as shipments_on_time,
    round(
        100.0 * sum(sla_breach_flag)::numeric / nullif(count(*), 0)::numeric,
        2
    )                                      as breach_rate_pct,
    avg(days_in_transit)                   as avg_days_in_transit,
    case
        when 100.0 * sum(sla_breach_flag)::numeric / nullif(count(*), 0)::numeric
             > {{ var('sla_breach_threshold_pct') }}
        then 'ALERT'
        else 'WITHIN_SLA'
    end                                    as sla_status
from shipments
where shipped_at is not null
group by 1, 2, 3
