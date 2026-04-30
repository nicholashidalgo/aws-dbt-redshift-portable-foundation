{{ config(materialized='table') }}

-- Reconciliation summary across raw vs staging vs marts.
-- Acts as a single-pane health indicator for the data platform.
-- Reads from sources and downstream models to surface row-count drift.

with raw_orders as (
    select count(*) as raw_orders_count from {{ source('raw', 'orders') }}
),
stg_orders_count as (
    select count(*) as stg_orders_count from {{ ref('stg_orders') }}
),
fct_orders_count as (
    select count(*) as fct_orders_count from {{ ref('fct_orders') }}
),
raw_lines as (
    select count(*) as raw_lines_count from {{ source('raw', 'order_lines') }}
),
fct_lines as (
    select count(*) as fct_lines_count from {{ ref('fct_order_lines') }}
),
revenue_recon as (
    select
        round(sum(order_total_amount), 2) as raw_total_revenue
    from {{ source('raw', 'orders') }}
    where order_status != 'CANCELED'
),
fct_revenue as (
    select
        round(sum(order_total_amount), 2) as fct_total_revenue
    from {{ ref('fct_orders') }}
    where is_canceled_flag = 0
)
select
    current_timestamp                              as recon_run_at,
    raw_orders.raw_orders_count,
    stg_orders_count.stg_orders_count,
    fct_orders_count.fct_orders_count,
    raw_orders.raw_orders_count - fct_orders_count.fct_orders_count
                                                   as orders_count_drift,
    raw_lines.raw_lines_count,
    fct_lines.fct_lines_count,
    raw_lines.raw_lines_count - fct_lines.fct_lines_count
                                                   as lines_count_drift,
    revenue_recon.raw_total_revenue,
    fct_revenue.fct_total_revenue,
    round(revenue_recon.raw_total_revenue - fct_revenue.fct_total_revenue, 2)
                                                   as revenue_drift_amount,
    case
        when raw_orders.raw_orders_count = fct_orders_count.fct_orders_count
         and raw_lines.raw_lines_count   = fct_lines.fct_lines_count
        then 'PASS'
        else 'FAIL'
    end                                            as recon_status
from raw_orders
cross join stg_orders_count
cross join fct_orders_count
cross join raw_lines
cross join fct_lines
cross join revenue_recon
cross join fct_revenue
