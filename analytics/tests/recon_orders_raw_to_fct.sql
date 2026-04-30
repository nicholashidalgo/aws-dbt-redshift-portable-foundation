-- Reconciliation test: raw.orders count must equal fct_orders count.
-- Tolerance = 0% (no drift permitted).
-- This test fails the build if the load layer drops or duplicates rows.

with src as (
    select count(*) as raw_count from {{ source('raw', 'orders') }}
),
tgt as (
    select count(*) as fct_count from {{ ref('fct_orders') }}
)
select
    src.raw_count,
    tgt.fct_count,
    src.raw_count - tgt.fct_count as drift
from src cross join tgt
where src.raw_count != tgt.fct_count
