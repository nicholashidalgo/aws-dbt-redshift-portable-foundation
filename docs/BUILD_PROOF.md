# Build Proof

Captured at last clean run on Postgres 16 locally.

## dbt run

```
Found 23 models, 108 data tests, 1 seed, 11 sources, 466 macros
Concurrency: 4 threads (target='dev')

Finished running 9 table models, 14 view models in 0 hours 0 minutes and 3.33 seconds (3.33s).
Done. PASS=23 WARN=0 ERROR=0 SKIP=0 NO-OP=0 TOTAL=23
```

## dbt test

```
Finished running 108 data tests in 0 hours 0 minutes and 3.66 seconds (3.66s).
Done. PASS=108 WARN=0 ERROR=0 SKIP=0 NO-OP=0 TOTAL=108
```

## Row counts after build

| Layer        | Object                          | Rows    |
|--------------|----------------------------------|--------:|
| raw          | orders                           |  18,000 |
| raw          | order_lines                      |  53,794 |
| raw          | shipments                        |  13,673 |
| marts        | fct_orders                       |  18,000 |
| marts        | fct_order_lines                  |  53,794 |
| marts        | fct_shipments                    |  13,673 |
| marts        | dim_customers                    |   8,000 |
| marts        | dim_products                     |     250 |
| features     | fct_customer_ml_features         |   8,000 |
| features     | fct_order_ml_features            |  18,000 |
| ops          | ops_sla_daily                    |   9,937 |
| ops          | ops_reconciliation_summary       |       1 |
| ops (seed)   | ops_run_log                      |      10 |

Reconciliation status: PASS (raw orders count == fct_orders count, raw lines == fct lines).
