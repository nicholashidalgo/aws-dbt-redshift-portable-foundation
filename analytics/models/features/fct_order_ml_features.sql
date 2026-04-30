{{ config(
    materialized='table',
    indexes=[{'columns': ['customer_id']}, {'columns': ['order_id']}]
) }}

-- Order-grain ML feature mart.  All customer-level signals are computed
-- as of the order_date using ONLY activity that occurred BEFORE the current
-- order.  This makes the table safe for training return-likelihood, churn,
-- and fulfillment-risk models without label leakage.
--
-- Redshift portability: distkey(customer_id), sortkey(order_id, order_date).

with orders as (
    select
        order_id,
        customer_id,
        order_date,
        channel_code,
        region_code,
        order_total_amount,
        gross_margin_amount,
        net_line_amount,
        has_sla_breach,
        has_return_flag,
        is_canceled_flag
    from {{ ref('fct_orders') }}
    where is_canceled_flag = 0
),

-- All prior completed orders for the same customer, strictly before this order.
prior_orders as (
    select
        a.order_id                                       as scoring_order_id,
        a.order_date                                     as scoring_order_date,
        b.order_id                                       as prior_order_id,
        b.order_date                                     as prior_order_date,
        b.order_total_amount                             as prior_order_total,
        b.has_return_flag                                as prior_has_return,
        b.has_sla_breach                                 as prior_has_sla_breach
    from orders a
    -- self-join: only rows from the same customer placed before the current order
    join orders b
        on  b.customer_id    = a.customer_id
        and b.order_date     < a.order_date
        and b.order_id      != a.order_id
),

-- Point-in-time RFM windows
pit_rfm as (
    select
        scoring_order_id,
        scoring_order_date,
        count(distinct prior_order_id)                                    as orders_lifetime_pit,
        count(distinct case
            when prior_order_date >= scoring_order_date - interval '30 day'
            then prior_order_id end)                                      as orders_30d_pit,
        count(distinct case
            when prior_order_date >= scoring_order_date - interval '90 day'
            then prior_order_id end)                                      as orders_90d_pit,
        avg(prior_order_total)                                            as avg_order_value_pit,
        -- days between most-recent prior order and this order (recency)
        (scoring_order_date - max(prior_order_date))::int                 as days_since_last_order_pit
    from prior_orders
    group by scoring_order_id, scoring_order_date
),

-- Point-in-time return rate (prior orders only)
pit_returns as (
    select
        scoring_order_id,
        case when count(distinct prior_order_id) > 0
             then round(
                 sum(prior_has_return)::numeric
                 / nullif(count(distinct prior_order_id), 0)::numeric, 4)
             else null end                                                as return_rate_pit
    from prior_orders
    group by scoring_order_id
),

-- Point-in-time late shipment rate (prior orders only)
pit_sla as (
    select
        scoring_order_id,
        case when count(distinct prior_order_id) > 0
             then round(
                 sum(prior_has_sla_breach)::numeric
                 / nullif(count(distinct prior_order_id), 0)::numeric, 4)
             else null end                                                as late_shipment_rate_pit
    from prior_orders
    group by scoring_order_id
),

-- Channel mix as of this order (prior orders only)
pit_channel as (
    select
        po.scoring_order_id,
        round(
            sum(case when o.channel_code = 'DTC_WEB'    then 1 else 0 end)::numeric
            / nullif(count(*), 0)::numeric, 4)                           as channel_mix_dtc_web,
        round(
            sum(case when o.channel_code = 'DTC_APP'    then 1 else 0 end)::numeric
            / nullif(count(*), 0)::numeric, 4)                           as channel_mix_dtc_app,
        round(
            sum(case when o.channel_code = 'DTC_RETAIL' then 1 else 0 end)::numeric
            / nullif(count(*), 0)::numeric, 4)                           as channel_mix_dtc_retail
    from prior_orders po
    join orders o on o.order_id = po.prior_order_id
    group by po.scoring_order_id
)

select
    o.order_id,
    o.customer_id,
    o.order_date                                                          as feature_snapshot_date,

    -- Point-in-time customer history (all nulls = first order for this customer)
    coalesce(rfm.orders_30d_pit,   0)                                    as order_frequency_30d,
    coalesce(rfm.orders_90d_pit,   0)                                    as order_frequency_90d,
    coalesce(rfm.orders_lifetime_pit, 0)                                  as order_frequency_lifetime,
    rfm.avg_order_value_pit                                               as avg_order_value,
    rfm.days_since_last_order_pit                                         as days_since_last_order,

    -- Current order signals (known at scoring time)
    o.order_total_amount,
    case when coalesce(o.net_line_amount, 0) > 0
         then round(o.gross_margin_amount / nullif(o.net_line_amount, 0), 4)
         else null end                                                    as gross_margin_rate,
    o.has_sla_breach,
    o.has_return_flag                                                     as has_return,

    -- Point-in-time rates from prior orders
    coalesce(ret.return_rate_pit, 0)                                     as return_rate_prior,
    coalesce(sla.late_shipment_rate_pit, 0)                              as late_shipment_rate_prior,

    -- Point-in-time channel mix from prior orders
    coalesce(ch.channel_mix_dtc_web,    0)                               as channel_mix_dtc_web,
    coalesce(ch.channel_mix_dtc_app,    0)                               as channel_mix_dtc_app,
    coalesce(ch.channel_mix_dtc_retail, 0)                               as channel_mix_dtc_retail,

    -- Is this customer's first order? (no prior activity)
    case when rfm.orders_lifetime_pit is null then 1 else 0 end          as is_first_order_flag

from orders o
left join pit_rfm     rfm on o.order_id = rfm.scoring_order_id
left join pit_returns ret on o.order_id = ret.scoring_order_id
left join pit_sla     sla on o.order_id = sla.scoring_order_id
left join pit_channel ch  on o.order_id = ch.scoring_order_id
