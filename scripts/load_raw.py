"""
Load raw CSV files into Postgres `raw` schema.

This is the local Postgres equivalent of an AWS S3 → Redshift COPY pattern:
  Postgres path:   COPY raw.<table> FROM '/path/to/file.csv' CSV HEADER
  Redshift path:   COPY raw.<table> FROM 's3://bucket/path/file.csv'
                     IAM_ROLE 'arn:aws:iam::...:role/redshift-copy-role'
                     CSV IGNOREHEADER 1 REGION 'us-east-1'

Both are bulk-load patterns. The DDL types are written to be Redshift-compatible
(no Postgres-only types like JSONB or arrays). See docs/REDSHIFT_PORTABILITY.md.
"""

import os
import psycopg2
from pathlib import Path

DB_HOST = os.getenv("DB_HOST", "localhost")
DB_NAME = os.getenv("DB_NAME", "retail_oms")
DB_USER = os.getenv("DB_USER", "dbtuser")
DB_PASS = os.getenv("DB_PASS", "dbtpass")
DB_PORT = int(os.getenv("DB_PORT", "5432"))

RAW_DIR = Path(__file__).resolve().parent.parent / "data" / "raw"

DDL = """
DROP SCHEMA IF EXISTS raw CASCADE;
CREATE SCHEMA raw;

CREATE TABLE raw.regions (
  region_code VARCHAR(8),
  region_name VARCHAR(64)
);

CREATE TABLE raw.channels (
  channel_code VARCHAR(16),
  channel_name VARCHAR(64),
  status       VARCHAR(16)
);

CREATE TABLE raw.brands (
  brand_id          VARCHAR(8),
  brand_name        VARCHAR(64),
  brand_description VARCHAR(256),
  status            VARCHAR(16)
);

CREATE TABLE raw.products (
  product_id        VARCHAR(16),
  brand_id          VARCHAR(8),
  category          VARCHAR(32),
  product_name      VARCHAR(128),
  list_price_usd    NUMERIC(10,2),
  standard_cost_usd NUMERIC(10,2),
  status            VARCHAR(16),
  launched_date     DATE
);

CREATE TABLE raw.product_variants (
  variant_id  VARCHAR(16),
  product_id  VARCHAR(16),
  sku         VARCHAR(64),
  size        VARCHAR(8),
  color       VARCHAR(16),
  on_hand_qty INTEGER,
  status      VARCHAR(16)
);

CREATE TABLE raw.customers (
  customer_id    VARCHAR(16),
  full_name      VARCHAR(128),
  email          VARCHAR(128),
  region_code    VARCHAR(8),
  customer_type  VARCHAR(16),
  signup_date    DATE,
  loyalty_tier   VARCHAR(16)
);

CREATE TABLE raw.orders (
  order_id            VARCHAR(16),
  customer_id         VARCHAR(16),
  channel_code        VARCHAR(16),
  region_code         VARCHAR(8),
  order_timestamp     TIMESTAMP,
  order_status        VARCHAR(16),
  currency_code       VARCHAR(8),
  subtotal_amount     NUMERIC(12,2),
  tax_amount          NUMERIC(12,2),
  shipping_amount     NUMERIC(12,2),
  order_total_amount  NUMERIC(12,2)
);

CREATE TABLE raw.order_lines (
  order_line_id     VARCHAR(16),
  order_id          VARCHAR(16),
  variant_id        VARCHAR(16),
  product_id        VARCHAR(16),
  quantity          INTEGER,
  unit_price_amount NUMERIC(10,2),
  line_amount       NUMERIC(12,2),
  discount_amount   NUMERIC(10,2),
  line_status       VARCHAR(16)
);

CREATE TABLE raw.shipments (
  shipment_id          VARCHAR(16),
  order_id             VARCHAR(16),
  carrier              VARCHAR(16),
  shipped_at           TIMESTAMP,
  promised_delivery_at TIMESTAMP,
  actual_delivery_at   TIMESTAMP,
  shipment_status      VARCHAR(16),
  sla_breach_flag      INTEGER
);

CREATE TABLE raw.returns (
  return_id        VARCHAR(16),
  order_id         VARCHAR(16),
  return_timestamp TIMESTAMP,
  return_reason    VARCHAR(32),
  refund_amount    NUMERIC(12,2),
  currency_code    VARCHAR(8),
  return_status    VARCHAR(16)
);

CREATE TABLE raw.payments (
  payment_id     VARCHAR(16),
  order_id       VARCHAR(16),
  payment_method VARCHAR(16),
  amount         NUMERIC(12,2),
  currency_code  VARCHAR(8),
  captured_at    TIMESTAMP,
  payment_status VARCHAR(16)
);
"""

LOAD_ORDER = [
    "regions","channels","brands","products","product_variants",
    "customers","orders","order_lines","shipments","returns","payments"
]


def main():
    conn = psycopg2.connect(host=DB_HOST, dbname=DB_NAME,
                            user=DB_USER, password=DB_PASS, port=DB_PORT)
    conn.autocommit = True
    cur = conn.cursor()

    print("Creating raw schema and DDL...")
    cur.execute(DDL)

    for tbl in LOAD_ORDER:
        path = RAW_DIR / f"{tbl}.csv"
        with path.open("r") as f:
            cur.copy_expert(f"COPY raw.{tbl} FROM STDIN WITH CSV HEADER", f)
        cur.execute(f"SELECT COUNT(*) FROM raw.{tbl}")
        n = cur.fetchone()[0]
        print(f"  loaded raw.{tbl:20s} {n:>8,} rows")

    cur.close(); conn.close()
    print("Done.")


if __name__ == "__main__":
    main()
