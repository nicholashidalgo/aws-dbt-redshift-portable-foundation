# Code Review Summary

Two independent code reviews were conducted before publication: one from a hiring-manager lens for a Sr. Manager Data & ML Engineering role, and one from a portfolio-readiness lens.

## Aggregate finding

Pre-fix score: 74/100. Reviews identified one blocker, several high-severity issues, and multiple medium/low polish items. This patch pass addressed the blocker, the highest-risk production-readiness issues, and selected documentation and repository hygiene items.

## Items addressed

| Severity | Area | Finding | Resolution |
|---|---|---|---|
| BLOCKER | ML feature design | Point-in-time leakage in `fct_order_ml_features`: historical orders were joined to current-date customer features, making the table unsafe for model training | Rewrote `fct_order_ml_features` to compute all customer signals (frequency 30d/90d/lifetime, return rate, late-shipment rate, channel mix, recency) as of each `order_date` using only prior-order activity. Added `is_first_order_flag` for first-order cohort handling. |
| HIGH | Data quality gate | SLA breach CI test fired only at 5× the configured threshold (25%) via a `* 5` multiplier — not a real production gate | Removed multiplier. Test now blocks at 15% (hard error). The 5% operational threshold is enforced separately by `ops_sla_daily.sla_status = 'ALERT'`. Documented in README Known v1 Boundaries. |
| HIGH | ML feature naming | Order-grain features used misleading names: `avg_order_value` for a single-order total, `late_shipment_rate` and `return_rate` for 0/1 flags | Renamed: `order_total_amount`, `has_sla_breach`, `has_return`. Prior-history rates are now named `return_rate_prior` and `late_shipment_rate_prior`. |
| HIGH | ML feature design | `risk_flag` collapsed three unrelated risk conditions (new customer, dormant, high returner) into one undifferentiated signal | Split into three separate columns: `is_new_customer_flag`, `is_dormant_flag`, `is_high_returner_flag`. Removed redundant fourth condition (null orders lifetime was logically identical to null last_order_date). |
| HIGH | CI/CD package versions | `dbt-core==1.11.*` paired with `dbt-postgres==1.10.*` — a cross-minor-version pin that dbt's adapter compatibility matrix does not support | Created `analytics/requirements.txt` with `dbt-core==1.10.* dbt-postgres==1.10.*`. Both workflows now use `pip install -r analytics/requirements.txt`. Added `analytics/packages.yml` for `dbt-utils`. Removed `dbt deps || true` bypass. |
| HIGH | Portability documentation | `REDSHIFT_PORTABILITY.md` claimed `EXTRACT(epoch FROM ts)` behaves identically on Redshift — true for scalar timestamps, false for interval-producing timestamp subtraction | Updated §5 with a dedicated subsection on timestamp subtraction differences. Documented `DATEDIFF` as the portable replacement. Added inline migration note in `stg_shipments.sql`. Added VARCHAR sizing guidance. |
| MEDIUM | Release pipeline | `deploy-staging` job ran against `--target ci` (same schema as CI), not an isolated staging schema | Added `staging` target to `profiles.yml` using `dbt_staging` schema. Updated `release.yml` deploy-staging to use `--target staging`. Added missing `--health-timeout 5s` to Postgres health check options. Added `dbt deps` step to staging job. |
| MEDIUM | Testing gaps | No test verifying `ops_reconciliation_summary.recon_status = PASS`; no range checks on numeric metrics | Added `tests/recon_status_must_pass.sql`. Added `dbt_utils.expression_is_true` range checks: `order_total_amount >= 0` on `fct_orders`, `gross_margin_rate` bounds on `fct_order_lines`, `return_rate` between 0 and 1 on `fct_customer_ml_features`. Added `relationships` test from `fct_order_ml_features.order_id` to `fct_orders`. |
| MEDIUM | Repo hygiene | No `packages.yml`; `dbt deps` was skipped with `|| true`; no `requirements.txt`; `ra3_node: true` in Redshift Serverless profile | Added `packages.yml`, `requirements.txt`, removed `ra3_node: true`, added comment. |
| MEDIUM | Documentation accuracy | README claimed `feature_snapshot_date` preserved history "when materialized as incremental" — the model was `materialized='table'` | Updated README ML section to accurately describe `fct_customer_ml_features` as a current-period snapshot. Incremental history deferred to v0.2.0, documented in Known v1 Boundaries. Updated `RUNBOOK.md` hourly incremental note. |
| LOW | Release workflow realism | No rollback workflow despite RUNBOOK.md describing rollback steps | Added `.github/workflows/rollback.yml` as a `workflow_dispatch` stub with five documented stages: validate → restore → rebuild → verify → publish summary. |
| LOW | Local setup instruction | `cp analytics/profiles.yml ~/.dbt/profiles.yml` would silently overwrite an existing dbt config | Replaced with `export DBT_PROFILES_DIR=$(pwd)/analytics` in README local run instructions. |

## Items deliberately deferred

- **`fct_customer_ml_features` incremental materialization**: Model remains `materialized='table'` (current-period snapshot). Converting to incremental with daily snapshot history requires `unique_key=['customer_id','feature_snapshot_date']` and `incremental_strategy='merge'`. Deferred to v0.2.0. Documented clearly in README and model header.
- **5% SLA warn-severity test in CI**: dbt's `severity: warn` on generic tests requires dbt Cloud or a custom alerting integration to route non-blocking failures to PagerDuty/Slack. The 15% hard-error gate is in CI; the 5% operational threshold is enforced via `ops_sla_daily.sla_status`. A `severity: warn` dbt test at 5% is deferred to v0.2.0.
- **Source freshness on reference tables**: `customers`, `payments`, `order_lines` do not have `loaded_at_field` / freshness checks. Low-risk for portfolio; deferred.
- **Live Redshift production target**: `profiles.yml` contains a complete Redshift Serverless template. Activation requires AWS credentials. Deferred by design (portfolio scope).
- **Incremental models for mart layer**: `fct_orders`, `fct_order_lines`, `fct_shipments` are full-refresh tables. Incremental pattern deferred to v0.2.0 per RUNBOOK.md note.
- **dbt-utils additional test coverage**: Only range checks added. `dbt_utils.not_constant`, `expression_is_true` for margin rate trend, and inter-order gap features are deferred.

## Validation

Commands run locally against PostgreSQL 16 after all patches applied:

```
dbt deps             → Installed dbt_utils 1.3.3. OK.
dbt parse            → Parsed 23 models, 119 tests. OK. (deprecation warnings for
                       relationships test syntax are dbt 1.11 vs 1.10 API; non-blocking)
dbt seed             → 1 seed (ops_run_log, 10 rows). PASS.
dbt run              → 23 models. PASS=23 WARN=0 ERROR=0 in 1.91s.
dbt test             → 119 tests. PASS=119 WARN=0 ERROR=0 in 1.76s.
```

Final test count: **119 passing** (up from 108). Net new tests: 11 (3 flag-column accepted_values on `fct_customer_ml_features`; 4 feature-column tests on `fct_order_ml_features` including relationships; 3 `dbt_utils.expression_is_true` range checks; 1 recon gate singular test).

## Known v1 Boundaries

| Item | Status |
|---|---|
| dbt models (23), tests (119), CI pipeline, data quality gates | Fully implemented |
| `fct_order_ml_features` point-in-time safety | Fully implemented |
| Staging → production release workflow control flow | Simulated — staging runs real Postgres; production deploy step documents intent via `echo` |
| Rollback workflow | Stub implemented — control flow documented; live execution deferred to v0.2.0 |
| Post-deploy verification checks | Simulated — `post-verify` job documents intended queries |
| `ops_run_log` population at runtime | Simulated as seed CSV; in production an orchestrator writes rows |
| `fct_customer_ml_features` daily snapshot history | Deferred to v0.2.0 — currently a current-period table (not incremental) |
| SLA 5% warn-severity CI test | Deferred to v0.2.0 — operational enforcement via `ops_sla_daily`; CI gate at 15% |
| Redshift live target | Not implemented in v1 — full profile template in `profiles.yml` |
| Incremental materialization for mart models | Deferred to v0.2.0 |
