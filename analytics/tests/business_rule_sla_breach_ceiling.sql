-- SLA breach rate release gate.
--
-- Fires (blocks the build) when breach_rate_pct > 15% with >= 200 shipments
-- in the configured dq_recent_days window.  15% is the hard error threshold.
--
-- Monitoring threshold (5% = sla_breach_threshold_pct) is enforced operationally
-- via ops_sla_daily.sla_status = 'ALERT', which feeds CloudWatch / on-call alerts
-- without blocking CI.  See README — Known v1 Boundaries.

with recent_shipments as (
    select *
    from {{ ref('fct_shipments') }}
    where shipped_at >= current_date - interval '{{ var("dq_recent_days") }} day'
),
breach_rate as (
    select
        count(*)                                                          as sample_size,
        100.0 * sum(sla_breach_flag)::numeric
            / nullif(count(*), 0)::numeric                               as breach_rate_pct
    from recent_shipments
)
select sample_size, breach_rate_pct
from breach_rate
where sample_size >= 200
  and breach_rate_pct > 15.0
