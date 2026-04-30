# Runbook — AWS dbt Redshift-Portable Foundation

On-call procedures, common failure modes, and recovery paths. Designed for the operating shape of an analytics engineering team supporting governed data products.

## Routine operations

### Daily full refresh

**Schedule:** 02:00 UTC, runs against production target.
**Duration target:** under 30 minutes.
**SLA:** complete by 06:00 UTC so morning executive reports are fresh.

**Steps the orchestrator performs:**
1. Ingest new raw files from source systems to S3 raw zone.
2. Run `COPY` from S3 into Redshift `raw` schema.
3. `dbt build --target prod --select state:modified+ source_status:fresher+`.
4. Verify `ops_reconciliation_summary.recon_status = 'PASS'`.
5. Verify `ops_sla_daily` has rows for today's date.
6. Write summary row to `ops_run_log` with `status`, `dq_checks_passed`, `dq_checks_failed`, `release_version`.

### Hourly incremental

**Schedule:** every hour at :00.
**Duration target:** under 5 minutes.
**Models in scope:** orders, order_lines, shipments, payments only. Features and ops marts run nightly.

**Note (v1):** All models in this release are full-refresh tables or views; incremental materialization is deferred to v0.2.0. In a live deployment, `fct_orders`, `fct_order_lines`, and `fct_shipments` would use `materialized='incremental'` with `unique_key` set to their respective primary keys.

### Nightly features refresh

**Schedule:** 03:00 UTC, after daily full refresh completes.
**Models:** `fct_customer_ml_features`, `fct_order_ml_features`.
**SLA:** complete by 04:00 UTC so morning ML scoring jobs have fresh features.

## Failure runbooks

### Failure: `dbt run` fails on a single model

**Symptom:** Slack alert: `dbt run failed: <model_name>`.

**Triage:**
1. Pull `target/run_results.json` from the failed run artifact.
2. Identify the failing model and the SQL error.
3. Check whether upstream sources are healthy: `select count(*) from raw.<source> where loaded_at >= current_date - 1`.
4. Check recent PRs to the failing model.

**Recovery:**
- If transient (deadlock, timeout): re-run the failed model and downstream: `dbt run --select <model>+`.
- If persistent (logic error from a recent merge): roll back the merge or hotfix forward. Do not bypass tests.

### Failure: reconciliation drift

**Symptom:** `ops_reconciliation_summary.recon_status = 'FAIL'`. Drift between raw and fct row counts or revenue totals.

**Triage:**
1. Query `ops_reconciliation_summary` to see which counts diverged.
2. Run `select count(*) from raw.orders` and `select count(*) from dbt_prod_marts.fct_orders`. Compare.
3. Check for newly canceled orders or returns processed mid-run.
4. Inspect the `state:modified` set for the latest deploy.

**Recovery:**
- If drift is within tolerance and explainable (canceled orders mid-run): document and proceed.
- If drift is unexplained: hold the production approval gate. Do not promote until reconciliation passes.

### Failure: SLA breach alert

**Symptom:** `ops_sla_daily.sla_status = 'ALERT'` for any carrier+channel for the current day.

**Triage:**
1. Query `ops_sla_daily where ship_date = current_date` to see breach rate by carrier and channel.
2. Drill to `fct_shipments where shipped_at >= current_date and sla_breach_flag = 1` to see specific orders.
3. Distinguish data quality breach (bad timestamps) from operational breach (real fulfillment delay).

**Recovery:**
- Operational breach: escalate to fulfillment ops with the carrier+channel breakdown. This is not a data platform issue.
- Data quality breach: validate `promised_delivery_at` and `actual_delivery_at` source values. Check for timezone drift or null-handling regressions in `int_shipments_sla`.

### Failure: source freshness error

**Symptom:** `dbt source freshness` returns `error` for `raw.orders` (last load > 90 days).

**Triage:**
1. Check the orchestrator log for the most recent `COPY` job for orders.
2. Verify S3 raw zone has new files arriving.
3. Verify upstream OMS is exporting on schedule.

**Recovery:**
- If upstream OMS is down: post status, do not refresh dependent marts (stale-but-correct beats wrong).
- If S3 prefix changed: update Glue catalog and the COPY job, then backfill missing days.

### Failure: CI pipeline broken on `main`

**Symptom:** post-merge CI run on main fails.

**Triage:**
1. Look at the last green CI run before the failure. Diff commits.
2. Re-run CI to rule out flakes.
3. If real, file an immediate revert PR.

**Recovery:**
- Default action: revert. A red main blocks all other merges.
- If revert is not safe (downstream commits depend on it): fix-forward in a high-priority PR.

### Failure: production deploy gate stuck

**Symptom:** release workflow paused at `production-approval` step for over 1 hour.

**Triage:**
1. Check who is in the GitHub Environment required-reviewers list.
2. Confirm the deploy was actually requested (not a stale workflow run).
3. Check for blocking pre-prod checks: `ops_reconciliation_summary` PASS, `ops_sla_daily` healthy.

**Recovery:**
- Approve in GitHub UI if pre-prod checks are clean.
- If pre-prod checks are not clean: cancel the workflow, fix the issue, restart the release.

## Rollback procedure

A bad release does not require a code rollback in the warehouse — it requires re-running the prior dbt build artifact. Steps:

1. Identify the last known-good `release_version` from `ops_run_log` where `status = 'SUCCESS'` and `recon_status = 'PASS'`.
2. Check out the matching git tag locally.
3. Trigger the release workflow with `release_version` set to the prior tag.
4. The release workflow will rebuild marts using the prior code.
5. Update `ops_run_log` with a manual entry: `status = 'ROLLBACK'`, `approved_by = <on-call>`, `rollback_required = true`.

For schema-breaking rollbacks (column drop, type change), an additional step is required: use `--full-refresh` on the rolled-back models to drop and recreate them.

## Contact

This is a portfolio repository. In a production setting, this section would list:
- on-call rotation (PagerDuty schedule)
- escalation path (Senior Manager Data Engineering → Director Data Platforms → CDO)
- vendor support contacts (AWS TAM, dbt Labs support tier)
- security incident response (per company runbook)
