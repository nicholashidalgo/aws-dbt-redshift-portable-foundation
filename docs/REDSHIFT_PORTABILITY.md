# Redshift Portability Notes

This document explains the deltas between the local PostgreSQL implementation and an Amazon Redshift Serverless target. The dbt project is designed so that switching the active dbt target from `dev` (Postgres) to `prod` (Redshift) requires no model rewrites for the common path — only the items below require attention.

## 1. Bulk load: `psql COPY` vs Redshift `COPY FROM S3`

**Local (Postgres):**
```sql
COPY raw.orders FROM STDIN WITH CSV HEADER
```
Implemented in `scripts/load_raw.py` via `cur.copy_expert(...)`.

**Redshift:**
```sql
COPY raw.orders
FROM 's3://retail-oms-raw/orders/'
IAM_ROLE 'arn:aws:iam::123456789012:role/RedshiftCopyRole'
CSV
IGNOREHEADER 1
REGION 'us-east-1'
COMPUPDATE OFF
STATUPDATE OFF;
```

Notes:
- The `IAM_ROLE` ARN must be attached to the Redshift cluster or workgroup; the role needs `s3:GetObject` on the bucket and `s3:ListBucket` on the prefix.
- Use `MANIFEST` for atomic loads when ingesting from many files.
- For incremental ingestion, use `COPY ... FROM 's3://.../staging/' INSERT INTO ... SELECT ... FROM staging` patterns or the Redshift Spectrum + `INSERT INTO ... SELECT` from external tables when the data is in Glue catalog.

## 2. DDL type compatibility

The `raw` schema DDL in `scripts/load_raw.py` was written using only types that exist in both Postgres and Redshift:

| Use | Postgres | Redshift | Notes |
|---|---|---|---|
| Short string keys | `VARCHAR(n)` | `VARCHAR(n)` | Both accept up to 65535 bytes |
| Money | `NUMERIC(p,s)` | `NUMERIC(p,s)` or `DECIMAL(p,s)` | Identical syntax |
| Timestamps | `TIMESTAMP` | `TIMESTAMP` | Redshift has no timezone-aware variant; use `TIMESTAMPTZ` explicitly if needed |
| Dates | `DATE` | `DATE` | Identical |
| Integer | `INTEGER` | `INTEGER` | Identical |
| Boolean | `BOOLEAN` | `BOOLEAN` | Identical |

**Avoided in raw DDL** (Postgres-only or Redshift-only):
- `JSONB`, arrays, `HSTORE` (Postgres-only)
- `SUPER` (Redshift-only)
- `IDENTITY(seed, step)` columns (Redshift uses different syntax)
- `GENERATED ... AS` columns (Postgres-only)

## 3. Distribution and sort keys

dbt model configs use `indexes` for Postgres. For Redshift, replace with `dist` and `sort` keys via the `dbt-redshift` adapter:

```sql
-- Postgres (current):
{{ config(
    materialized='table',
    indexes=[{'columns': ['order_date']}, {'columns': ['customer_id']}]
) }}

-- Redshift equivalent:
{{ config(
    materialized='table',
    dist='customer_id',
    sort=['order_date', 'customer_id']
) }}
```

| Model | Recommended Redshift dist/sort |
|---|---|
| `fct_orders` | `dist='customer_id', sort=['order_date','customer_id']` |
| `fct_order_lines` | `dist='order_id', sort=['order_date','brand_id']` |
| `fct_shipments` | `dist='order_id', sort=['shipped_at','carrier']` |
| `dim_customers` | `dist='customer_id', sort=['region_code']` |
| `dim_products` | `dist='product_id', sort=['brand_id']` |
| `fct_customer_ml_features` | `dist='customer_id', sort=['feature_snapshot_date']` |
| `fct_order_ml_features` | `dist='customer_id', sort=['order_id']` |
| `ops_sla_daily` | `dist='auto', sort=['ship_date','carrier']` |

Rationale: facts that join to a single dim are distributed by the dim key. Time-series scans get `sort` on the date column. Small dims (`<2M rows`) can use `dist='auto'` and Redshift will choose `ALL`.

## 4. MERGE / incremental strategy

Postgres has no native `MERGE` until v15+, and dbt-postgres uses `delete+insert` for incrementals. Redshift Serverless supports `MERGE INTO` natively.

**Recommended incremental config for Redshift:**
```sql
{{ config(
    materialized='incremental',
    unique_key='order_id',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
) }}
```

For high-volume facts, `incremental_strategy='append'` with deduplication windowed by `loaded_at` is faster but requires an explicit dedup model downstream.

## 5. SQL function deltas

| Postgres | Redshift | Action |
|---|---|---|
| `INTERVAL '30 day'` | `INTERVAL '30 day'` or `DATEADD(day, -30, current_date)` | Both work; `DATEADD` is more idiomatic and avoids edge cases in Redshift |
| `EXTRACT(epoch FROM scalar_timestamp)` | `EXTRACT(epoch FROM scalar_timestamp)` | Supported on both for a single timestamp value |
| `ts1 - ts2` (timestamp subtraction) | **Not equivalent** — see note below | Use `DATEDIFF` instead |
| `current_date - date_col` returns `int` | Returns `int` in Redshift too | Same |
| `::type` cast | `::type` cast | Redshift accepts PostgreSQL cast syntax; ANSI `CAST(x AS type)` is more portable |
| `||` string concat | `||` works | Same |
| `regexp_replace`, `regexp_matches` | `REGEXP_REPLACE`, `REGEXP_INSTR` | Different function names; check before using |
| `STRING_AGG` | `LISTAGG` | Rename in Redshift |
| Window functions | Identical syntax | No change |

**Timestamp subtraction — important Redshift difference:**

In PostgreSQL, `ts1 - ts2` produces an `INTERVAL`. You can then call `EXTRACT(epoch FROM interval_value)` to get seconds.

```sql
-- Postgres (works):
extract(epoch from (actual_delivery_at - shipped_at)) / 86400.0  -- → float days
```

Redshift does **not** support `EXTRACT(epoch FROM interval)`. Subtracting two timestamps in Redshift returns an integer (days), not an interval, and the epoch extraction pattern will fail or silently return wrong results.

**Portable replacement using `DATEDIFF`:**

```sql
-- Portable (Postgres 13+ and Redshift):
datediff('day', shipped_at, actual_delivery_at)::numeric  -- → integer days
```

`stg_shipments.sql` uses the `EXTRACT(epoch …)` pattern. When porting to Redshift, replace line 13 with:

```sql
case when actual_delivery_at is not null
     then datediff('day', shipped_at, actual_delivery_at)::numeric
     else null end as days_in_transit
```

**INTERVAL arithmetic in WHERE clauses:**

`current_date - interval '30 day'` works in both engines. If you hit edge cases (e.g. inside a `BETWEEN` on Redshift), replace with:

```sql
dateadd(day, -30, current_date)
```

**VARCHAR sizing:**

Redshift limits total row width to 4 MB and has no unbounded `TEXT` type equivalent to PostgreSQL. Always specify explicit `VARCHAR(n)` bounds in raw DDL. The `scripts/load_raw.py` DDL already follows this convention. Avoid `VARCHAR(65535)` for columns that don't need it — Redshift allocates storage based on declared width.

## 6. Cost and performance considerations

**Redshift Serverless RPU cost model:**
- Billed per RPU-second, minimum 60 seconds per query
- Cold start adds ~5-10 seconds for the first query in an idle workgroup
- Auto-pause after 5 min idle reduces baseline cost

**Implications for this project:**
- Schedule `dbt run` in batches, not many short runs. One nightly full refresh + hourly incrementals beats per-query triggers.
- The `staging` layer is materialized as views in this project. On Redshift Serverless, view stacking can hurt query latency. Consider materializing high-traffic staging models as tables in production.
- `dbt build --select state:modified+` in CI keeps PR feedback fast and cheap.
- For the ML feature marts, schedule a separate nightly run rather than coupling to the orders refresh. Feature snapshots do not need sub-hourly freshness for most model use cases.

**Estimated cost for this project at production scale (rough order of magnitude):**
- Nightly full refresh: ~30-60 RPU-seconds = $0.05-0.10
- Hourly incrementals: 24 × 5 RPU-seconds = $0.20
- Storage: 50 GB compressed = $1.15/month
- Total monthly cost: < $30/month at this volume

Synthetic data here is small; real OMS volumes (millions of orders) push storage to 200 GB and runtime to ~2-5 RPU-minutes per refresh. Costs scale roughly linearly with volume.

## 7. IAM and Glue Catalog

In a full AWS-native deployment:

- **Glue Data Catalog** registers the external schema:
  ```sql
  CREATE EXTERNAL SCHEMA raw_external
  FROM DATA CATALOG
  DATABASE 'retail_oms_raw'
  IAM_ROLE 'arn:aws:iam::ACCOUNT:role/RedshiftSpectrumRole'
  ```
- Redshift Spectrum can then `SELECT` directly from S3-resident data without `COPY`, useful for cold/historical data.
- The `COPY` IAM role and the Spectrum IAM role can be the same role with both `s3:GetObject` and `glue:GetTable*` permissions, or split for least privilege.

## 8. What to change to flip from Postgres to Redshift

Concrete checklist:

1. Set `DBT_TARGET=prod` in CI/CD secrets
2. Provide `AWS_REDSHIFT_HOST`, `AWS_REDSHIFT_USER`, `AWS_REDSHIFT_PASSWORD`, `AWS_REDSHIFT_DATABASE` env vars
3. Replace ingestion: swap `scripts/load_raw.py` (psql `COPY` from local file) with a Glue job or Lambda that lands files in `s3://retail-oms-raw/` and a Redshift `COPY FROM S3` step
4. In each marts/features model, replace `indexes=[...]` with `dist=...` and `sort=[...]`
5. For incremental models, set `incremental_strategy='merge'`
6. Update CI workflow to run `dbt build --target prod` against Redshift Serverless test workgroup
7. Configure GitHub Environment `production-approval` with required reviewers
8. Add CloudWatch metric subscriptions for `ops_sla_daily.sla_status = 'ALERT'` and `ops_reconciliation_summary.recon_status = 'FAIL'`

Order of operations matters: stand up the Redshift workgroup and IAM role first, validate a single `COPY` works manually, then swap dbt target, then enable the production environment in the release workflow.
