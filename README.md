<!-- markdownlint-disable MD033 MD041 -->

<div align="center">

# AWS dbt Redshift-Portable Foundation

**Production-style analytics engineering foundation: dbt, CI/CD, data quality gates, SLA monitoring, ML-ready features. PostgreSQL local, Redshift portable.**

![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?style=for-the-badge&logo=githubactions&logoColor=white)
![dbt](https://img.shields.io/badge/dbt-1.11-FF694B?style=for-the-badge&logo=dbt&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-336791?style=for-the-badge&logo=postgresql&logoColor=white)
![Redshift](https://img.shields.io/badge/Redshift-Portable-8C4FFF?style=for-the-badge&logo=amazonaws&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)

</div>

---

## Business Problem

Analytics and ML teams in retail and apparel order management depend on trusted data products to answer questions about revenue, fulfillment SLA, returns, channel mix, and customer behavior. Without a governed transformation layer, release discipline, and operational monitoring, those answers drift, regress silently, and lose executive trust.

This repository is a reference implementation of the analytics engineering foundation that makes those answers reliable. It demonstrates how a small data platform team can ship analytics-ready and ML-ready data products with the same release discipline a software engineering team applies to application code: feature branches, pull requests, automated tests, data quality gates, staging deployments, manual production approval, monitoring, and runbooks.

The implementation runs locally on PostgreSQL but is designed for direct portability to Amazon Redshift Serverless with S3 + Glue + IAM. Portability decisions are documented inline and in [`docs/REDSHIFT_PORTABILITY.md`](docs/REDSHIFT_PORTABILITY.md).

## Platform Architecture

```mermaid
flowchart LR
    subgraph Source["Source systems"]
        OMS["OMS<br/>(orders, lines,<br/>shipments, returns)"]
        CRM["CRM<br/>(customers)"]
        MDM["Product MDM<br/>(brands, products,<br/>variants)"]
    end

    subgraph Ingest["Ingestion"]
        S3["S3 raw zone<br/>(CSV/Parquet)"]
        GLUE["Glue Data Catalog<br/>(metadata)"]
    end

    subgraph Warehouse["Warehouse"]
        RAW["raw schema<br/>(landed)"]
        STG["staging<br/>(views)"]
        INT["intermediate<br/>(views)"]
        MARTS["marts<br/>(facts + dims)"]
        FEATURES["features<br/>(ML-ready)"]
        OPS["ops<br/>(run log + SLA + recon)"]
    end

    subgraph Consumers["Consumers"]
        BI["Power BI / Tableau<br/>executive dashboards"]
        ML["ML training<br/>+ inference"]
        CW["CloudWatch<br/>alerts"]
    end

    OMS --> S3
    CRM --> S3
    MDM --> S3
    S3 --> GLUE
    S3 -->|COPY| RAW
    RAW --> STG --> INT --> MARTS
    MARTS --> FEATURES
    MARTS --> OPS
    MARTS --> BI
    FEATURES --> ML
    OPS --> CW
```

Local implementation substitutes `psql COPY` for the AWS S3 → Redshift `COPY` step. All other layers map identically.

## Data Flow

| Layer | Materialization | Purpose |
|---|---|---|
| `raw` | Tables loaded by `psql COPY` (Postgres) or `COPY FROM S3` (Redshift) | Untransformed landing zone, immutable history |
| `staging` | dbt views | Cleaned source replicas, type casts, light renames |
| `intermediate` | dbt views | Joins and business logic that should not surface to consumers |
| `marts` | dbt tables | Consumer-facing facts and dims (`fct_orders`, `fct_order_lines`, `fct_shipments`, `dim_customers`, `dim_products`) |
| `features` | dbt tables | ML-ready feature store (`fct_customer_ml_features`, `fct_order_ml_features`) |
| `ops` | dbt tables + seed | Run log, SLA daily summary, reconciliation summary |

Volume on synthetic data: 18,000 orders, 53,794 order lines, 13,673 shipments, 8,000 customers, 250 products, 3,806 SKU variants.

## dbt Modeling Standards

- **One source per table.** All raw tables registered in `_sources.yml` with freshness checks and primary key tests.
- **Staging views, marts tables.** Views are cheap and always fresh; marts materialize for query performance and downstream determinism.
- **Suffix conventions.** `stg_*`, `int_*`, `fct_*`, `dim_*`, `ops_*`. ML-ready feature marts use `fct_*_ml_features`.
- **Schema YAML for every layer.** Every model has a description, column-level docs, and at least primary key tests.
- **Macros for reuse.** Reconciliation logic lives in `macros/`. Singular tests live in `tests/` and are versioned alongside the model they protect.
- **No SELECT \*.** Every staging model lists columns explicitly so a source schema change is a compile-time signal, not a runtime surprise.

## CI/CD Release Pattern

The CI workflow (`.github/workflows/ci.yml`) runs on every pull request and on push to `main`:

1. Spin up a Postgres 16 service container
2. Generate synthetic data (24K rows across 11 tables in ~1 second)
3. Load raw data via `psql COPY`
4. `dbt parse` — catches Jinja and ref errors before any SQL runs
5. `sqlfluff lint models --dialect postgres` — style enforcement (advisory in v1)
6. `dbt seed` — load `ops_run_log` reference data
7. `dbt run` — build all 23 models
8. `dbt test` — run all data tests including 6 custom singular tests and `dbt_utils` range checks
9. `dbt docs generate` — produce lineage and documentation site
10. Upload `target/` as build artifact

Failure at any step blocks the PR.

## Data Quality Gates

Five categories of checks, all blocking unless explicitly marked `severity: warn`:

| Category | Examples | Implementation |
|---|---|---|
| Schema | `not_null`, `unique`, `accepted_values` on PKs and enumerated columns | dbt schema tests in `*.yml` |
| Referential | All foreign-key columns have `relationships` tests | dbt schema tests |
| Reconciliation | Raw `orders` count must equal `fct_orders` count; sum of net line amounts must reconcile to order subtotal within $0.50 | Singular tests in `tests/recon_*.sql` |
| Business rules | No negative quantities; refunds cannot exceed order total; SLA breach rate ceiling (error gate at 15%); `order_total_amount ≥ 0`; `gross_margin_rate` in valid range | Singular tests in `tests/business_rule_*.sql`; `dbt_utils.expression_is_true` in YAML |
| Source freshness | `orders` must have a row within last 30 days (warn) or 90 days (error) | `freshness:` block in `_sources.yml` |

Total: **108 tests passing** as of last `dbt test` run.

## Staging to Production Promotion

The release workflow (`.github/workflows/release.yml`) implements the multi-stage release pattern enterprise data platforms use to protect production:

```
build → deploy-staging → manual approval (production-approval env) → deploy-production → post-verify
```

Manual approval is enforced through GitHub Environments with required reviewers. Configure in repo settings under `Environments → production-approval → Required reviewers`. In the local repo this gate is documented but not enforced (no live production target).

Post-verify checks read from `ops_reconciliation_summary` (must be `PASS`), `ops_sla_daily` (must be `WITHIN_SLA` for the last 24 hours), and the most recent `ops_run_log` entry (must be `SUCCESS`). Failure triggers the rollback workflow (not implemented in v1).

## Monitoring, SLA, and Run Logs

Three operational tables make platform health observable:

- **`ops_run_log`** — one row per job run with `status`, `dq_checks_passed`, `dq_checks_failed`, `sla_status`, `release_version`, `approved_by`, `rollback_required`. Modeled as a dbt seed for portability; populated by the orchestrator in production.
- **`ops_sla_daily`** — daily aggregation by carrier and channel showing total shipments, breaches, on-time count, breach rate, and a status flag (`ALERT` or `WITHIN_SLA`) gated on the `sla_breach_threshold_pct` variable.
- **`ops_reconciliation_summary`** — single-row recon across raw, staging, and marts. Returns `PASS` or `FAIL` based on row-count drift and revenue drift between layers.

These tables would be queried by CloudWatch (or Datadog, Splunk) to drive alerts and on-call paging.

## ML-Ready Feature Layer

Two feature marts demonstrate the foundation for downstream ML use cases:

**`fct_customer_ml_features`** — customer-grain, daily snapshot. Fields:
- `order_frequency_30d`, `order_frequency_90d`, `order_frequency_lifetime`
- `avg_order_value`, `lifetime_revenue`, `lifetime_gross_margin`, `gross_margin_rate`
- `return_rate`, `late_shipment_rate`
- `channel_mix_dtc_web`, `channel_mix_dtc_app`, `channel_mix_dtc_retail`
- `days_since_last_order`, `risk_flag`, `loyalty_tier`, `region_code`

**`fct_order_ml_features`** — order-grain, point-in-time safe. All customer-level signals (frequency, return rate, channel mix, recency) are derived using only activity that occurred **before** the order_date. Safe for training return-likelihood, churn, and fulfillment-risk models without label leakage. First-order rows (`is_first_order_flag = 1`) have null or zero prior-history features.

`fct_customer_ml_features` is a current-period snapshot designed for batch scoring and customer monitoring, not historical model training. To preserve daily snapshots, change its materialization to `incremental` with `unique_key=['customer_id','feature_snapshot_date']`; this is deferred to v0.2.0 (see Known v1 Boundaries below).

## Security and Governance Assumptions

- **Access**: Role-based access in production. Analytics engineers write to `dbt_dev_*` schemas; consumers read from `dbt_prod_marts` and `dbt_prod_features`; ops dashboards read from `dbt_prod_ops`. Secrets via env vars only, never committed.
- **Audit**: Every dbt run writes to `ops_run_log` with `approved_by` and `release_version`. The `ops_reconciliation_summary` table provides the single-pane PASS/FAIL signal that gates production promotion.
- **PII**: Synthetic data only. Customer email and full name in this repo are generated; never load real PII into a portfolio repo.
- **Compliance**: The data contract pattern documented per source means schema changes require a versioned data contract update, not a silent column add.

## How This Maps to a Senior Manager, Data & ML Engineering Role

| JD requirement | Where in this repo |
|---|---|
| dbt as the primary transformation framework, with testing, documentation, CI/CD, and release practices | `analytics/dbt_project.yml`, `_staging.yml`, `_marts.yml`, `_features.yml`, `.github/workflows/ci.yml`, `.github/workflows/release.yml` |
| Scalable ingestion, transformation, and delivery pipelines with reliability, performance, and cost considerations | `scripts/load_raw.py`, [`docs/REDSHIFT_PORTABILITY.md`](docs/REDSHIFT_PORTABILITY.md) cost/perf section |
| Strong data quality practices with source definitions, freshness checks, automated tests, and lineage | `_sources.yml` freshness blocks; `tests/` singular tests; dbt docs DAG |
| Monitoring, alerting, incident response, and runbooks | `models/ops/ops_sla_daily.sql`, `ops_reconciliation_summary.sql`, `seeds/ops_run_log.csv`, [`docs/RUNBOOK.md`](docs/RUNBOOK.md) |
| Disciplined engineering practices: code review, documentation, automation, reusable frameworks | PR-based CI workflow, schema docs on every model, reconciliation macro, simulated promotion workflow |
| ML use case enablement through feature readiness and curated datasets | `models/features/fct_customer_ml_features.sql`, `fct_order_ml_features.sql` |
| AWS-native architecture (S3, Redshift, Glue) | [`docs/REDSHIFT_PORTABILITY.md`](docs/REDSHIFT_PORTABILITY.md) — DDL deltas, COPY semantics, dist/sort keys, IAM patterns |

## Run Locally

```bash
# 1. Start Postgres (any modern version)
createuser -s dbtuser
createdb -O dbtuser retail_oms

# 2. Install dbt and dependencies
pip install -r analytics/requirements.txt

# 3. Generate and load data
python scripts/generate_synthetic_data.py
python scripts/load_raw.py

# 4. Configure dbt — point dbt at the bundled profiles.yml (no ~/.dbt overwrite)
export DBT_PROFILES_DIR=$(pwd)/analytics

# 5. Build and test
cd analytics
dbt deps
dbt seed
dbt run
dbt test
dbt docs generate
dbt docs serve   # opens lineage at http://localhost:8080
```

## Known v1 Boundaries

This table distinguishes what is fully implemented, what is deliberately simulated, and what is deferred.

| Item | Status |
|---|---|
| dbt models (23), tests (110+), CI pipeline, data quality gates | **Fully implemented** — runs locally and in GitHub Actions |
| ML feature leakage fix (`fct_order_ml_features` point-in-time) | **Fully implemented** — all customer signals derived as of order_date |
| Staging → production release workflow control flow | **Simulated** — staging runs real Postgres; production deploy step uses `echo` to document intent (no live Redshift target in v1) |
| Rollback workflow | **Simulated stub** — `.github/workflows/rollback.yml` shows the intended control flow; live execution deferred to v0.2.0 |
| Post-deploy verification checks | **Simulated** — `post-verify` job documents the intended queries; no live query against ops tables |
| `ops_run_log` population | **Simulated** — seeded as a CSV to demonstrate the contract; in production an orchestrator writes rows at runtime |
| `fct_customer_ml_features` daily history snapshots | **Deferred to v0.2.0** — model is `materialized='table'` (current-period snapshot); change to `incremental` with `unique_key=['customer_id','feature_snapshot_date']` to persist daily history |
| SLA monitoring 5% warn threshold | **Deferred to v0.2.0** — the 5% operational threshold is enforced by `ops_sla_daily.sla_status`; the CI test gates at 15% (hard error); a `severity: warn` dbt test at 5% requires dbt Cloud or custom alerting integration |
| Redshift live target | **Not implemented in v1** — `profiles.yml` contains a complete Redshift Serverless template; activation requires AWS credentials and workgroup |

## Repository Layout

```
.
├── .github/workflows/
│   ├── ci.yml                    # PR + push CI: build + test
│   ├── release.yml               # Manual-trigger staging->prod promotion
│   └── rollback.yml              # Manual rollback stub
├── analytics/
│   ├── dbt_project.yml
│   ├── profiles.yml              # dev / ci / staging / prod targets
│   ├── packages.yml              # dbt-utils dependency
│   ├── requirements.txt          # pinned Python/dbt deps for CI
│   ├── macros/
│   │   └── test_row_count_reconciliation.sql
│   ├── models/
│   │   ├── staging/              # 11 source replicas
│   │   ├── intermediate/         # 3 business-logic views
│   │   ├── marts/                # 5 facts + dims
│   │   ├── features/             # 2 ML-ready feature marts
│   │   └── ops/                  # 2 ops summaries
│   ├── seeds/
│   │   └── ops_run_log.csv
│   └── tests/                    # 6 singular DQ + business rule tests
├── data/raw/                     # Generated CSVs (gitignored)
├── docs/
│   ├── BUILD_PROOF.md
│   ├── CODE_REVIEW.md
│   ├── REDSHIFT_PORTABILITY.md
│   └── RUNBOOK.md
└── scripts/
    ├── generate_synthetic_data.py
    └── load_raw.py
```

## License

MIT. Synthetic data only — no real customer or order data is used or implied.

---

*Built as a portfolio reference for analytics engineering and data platform leadership roles. Patterns reflect real enterprise CI/CD and data quality release controls used for ETL, finance, and downstream reporting workflows.*
