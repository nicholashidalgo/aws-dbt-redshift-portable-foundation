"""
Synthetic retail/apparel order management data generator.

Domain modeled after a multi-brand global footwear & apparel direct-to-consumer
+ wholesale operation. Entities reflect Order Management System (OMS) shape:
  - brands, products, variants (size/color)
  - customers, addresses, channels (DTC web, app, retail, wholesale)
  - orders, order_lines, shipments, returns, payments
  - fulfillment exceptions and SLA breaches

Volume targets (small-but-realistic for portfolio, fast for CI):
  - 6 brands
  - 250 products
  - ~1,500 variants
  - 8,000 customers
  - 18,000 orders
  - ~45,000 order_lines
  - ~16,500 shipments
  - ~2,200 returns

Output: CSVs in data/raw/, ready to load via dbt seeds OR via psql COPY.
"""

import csv
import os
import random
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

random.seed(42)

OUT = Path(__file__).resolve().parent.parent / "data" / "raw"
OUT.mkdir(parents=True, exist_ok=True)

# ---------- domain constants ----------

BRANDS = [
    ("BR01", "Trail Atlas",   "Performance running and trail"),
    ("BR02", "Loft & Larch",  "Comfort lifestyle footwear"),
    ("BR03", "Harbor Goods",  "Coastal lifestyle apparel"),
    ("BR04", "Field Cohort",  "Outdoor and hiking"),
    ("BR05", "Ridge Method",  "Technical mountain"),
    ("BR06", "Daybreak Lab",  "Recovery and slides"),
]

CATEGORIES = [
    "Running", "Trail", "Hiking", "Lifestyle", "Sandal", "Slide",
    "Boot", "Apparel-Top", "Apparel-Bottom", "Recovery"
]

CHANNELS = [
    ("DTC_WEB",    "Direct to Consumer Web"),
    ("DTC_APP",    "Direct to Consumer Mobile App"),
    ("DTC_RETAIL", "Owned Retail Stores"),
    ("WHOLESALE",  "Wholesale Partners"),
    ("MARKETPLACE","Authorized Marketplace"),
]

REGIONS = [
    ("NA", "North America"),
    ("EMEA", "Europe Middle East Africa"),
    ("APAC", "Asia Pacific"),
    ("LATAM", "Latin America"),
]

ORDER_STATUSES = ["CREATED", "CONFIRMED", "PICKED", "SHIPPED", "DELIVERED", "CANCELED"]
SHIP_STATUSES  = ["PENDING", "IN_TRANSIT", "DELIVERED", "EXCEPTION", "RETURNED"]
PAY_METHODS    = ["CARD", "PAYPAL", "APPLE_PAY", "GIFT_CARD", "INVOICE_NET30"]
RETURN_REASONS = ["SIZE_TOO_SMALL", "SIZE_TOO_LARGE", "NOT_AS_DESCRIBED",
                  "DEFECT", "CHANGED_MIND", "WRONG_ITEM", "LATE_DELIVERY"]

SIZES_FOOTWEAR = ["6", "6.5", "7", "7.5", "8", "8.5", "9", "9.5",
                  "10", "10.5", "11", "11.5", "12", "13"]
SIZES_APPAREL  = ["XS", "S", "M", "L", "XL", "XXL"]
COLORS = ["Black", "White", "Navy", "Olive", "Sand", "Charcoal",
          "Crimson", "Sky", "Forest", "Ash"]


def write_csv(name, header, rows):
    path = OUT / name
    with path.open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(header)
        w.writerows(rows)
    print(f"  wrote {path.relative_to(OUT.parent.parent)}  ({len(rows):,} rows)")


# ---------- generators ----------

def gen_brands():
    rows = [(bid, name, desc, "ACTIVE") for bid, name, desc in BRANDS]
    write_csv("brands.csv", ["brand_id","brand_name","brand_description","status"], rows)
    return rows

def gen_products(n=250):
    rows = []
    for i in range(1, n + 1):
        pid = f"P{i:05d}"
        brand = random.choice(BRANDS)
        cat   = random.choice(CATEGORIES)
        list_price = round(random.uniform(35, 280), 2)
        cost_price = round(list_price * random.uniform(0.32, 0.55), 2)
        rows.append((
            pid, brand[0], cat,
            f"{brand[1]} {cat} Style {i}",
            list_price, cost_price,
            "ACTIVE" if random.random() > 0.05 else "DISCONTINUED",
            (datetime(2022,1,1) + timedelta(days=random.randint(0,1000))).date().isoformat()
        ))
    write_csv("products.csv",
        ["product_id","brand_id","category","product_name","list_price_usd",
         "standard_cost_usd","status","launched_date"], rows)
    return rows

def gen_variants(products):
    rows = []
    vid_counter = 0
    for p in products:
        product_id, _, cat, *_ = p
        is_apparel = cat.startswith("Apparel")
        sizes = SIZES_APPAREL if is_apparel else SIZES_FOOTWEAR
        # not every product gets every size/color — realistic SKU sparsity
        chosen_sizes = random.sample(sizes, k=min(len(sizes), random.randint(3, 7)))
        chosen_colors = random.sample(COLORS, k=random.randint(2, 4))
        for s in chosen_sizes:
            for c in chosen_colors:
                vid_counter += 1
                vid = f"V{vid_counter:06d}"
                sku = f"{product_id}-{s.replace('.','x')}-{c[:3].upper()}"
                rows.append((
                    vid, product_id, sku, s, c,
                    random.randint(0, 850),  # on_hand_qty
                    "ACTIVE" if random.random() > 0.08 else "OUT_OF_STOCK"
                ))
    write_csv("product_variants.csv",
        ["variant_id","product_id","sku","size","color","on_hand_qty","status"], rows)
    return rows

def gen_customers(n=8000):
    rows = []
    first_names = ["Alex","Jordan","Taylor","Morgan","Riley","Casey","Jamie","Quinn",
                   "Avery","Reese","Sage","Drew","Hayden","Parker","Rowan"]
    last_names  = ["Reyes","Nguyen","Patel","Garcia","Smith","Johnson","Lee","Kim",
                   "Brown","Davis","Lopez","Martinez","Hernandez","Walker","Wright"]
    for i in range(1, n + 1):
        cid = f"C{i:07d}"
        region = random.choice(REGIONS)
        signup = datetime(2022,1,1) + timedelta(days=random.randint(0,1300))
        rows.append((
            cid,
            f"{random.choice(first_names)} {random.choice(last_names)}",
            f"customer_{i}@example.com",
            region[0],
            "MEMBER" if random.random() > 0.35 else "GUEST",
            signup.date().isoformat(),
            random.choice(["FREE","PLUS","PRO"]) if random.random() > 0.6 else None
        ))
    write_csv("customers.csv",
        ["customer_id","full_name","email","region_code","customer_type",
         "signup_date","loyalty_tier"], rows)
    return rows

def gen_orders(customers, variants, n=18000):
    """Generate orders with 1-5 lines each. Some orders are deliberately broken
    to feed data quality tests (orphan refs, negative qty etc.) — but only in
    raw_quarantine, not in the main raw tables. Here we keep raw clean and let
    DQ checks catch domain rule violations like negative discounts, zero qty."""
    orders = []
    lines  = []
    shipments = []
    returns = []
    payments = []

    line_seq = 0
    ship_seq = 0
    pay_seq  = 0
    ret_seq  = 0

    start = datetime(2024, 1, 1, tzinfo=timezone.utc)
    end   = datetime(2026, 4, 1, tzinfo=timezone.utc)
    span_days = (end - start).days

    active_variants = [v for v in variants if v[6] == "ACTIVE"]

    for i in range(1, n + 1):
        oid = f"O{i:08d}"
        cust = random.choice(customers)
        chan = random.choice(CHANNELS)
        order_dt = start + timedelta(days=random.randint(0, span_days),
                                     seconds=random.randint(0, 86400))
        # weight toward DELIVERED, small share canceled or in-flight
        status = random.choices(
            ORDER_STATUSES,
            weights=[2, 4, 6, 8, 60, 20],  # last is CANCELED-like distribution
            k=1
        )[0]
        # actual canceled rate ~5%
        if random.random() < 0.05:
            status = "CANCELED"
        elif status not in ("DELIVERED", "CANCELED") and (datetime.now(timezone.utc) - order_dt).days > 30:
            status = "DELIVERED"

        currency = {"NA":"USD","EMEA":"EUR","APAC":"JPY","LATAM":"MXN"}[cust[3]]
        n_lines = random.randint(1, 5)
        order_subtotal = 0.0

        for _ in range(n_lines):
            line_seq += 1
            v = random.choice(active_variants)
            qty = random.randint(1, 3)
            unit_price = float(next(p[4] for p in [(p[0],p[1],p[2],p[3],p[4]) for p in PRODUCTS_CACHE] if p[0] == v[1]))
            unit_price = round(unit_price * random.uniform(0.85, 1.0), 2)  # promo
            line_total = round(unit_price * qty, 2)
            discount   = round(line_total * random.choice([0,0,0,0.10,0.15,0.20]), 2)
            order_subtotal += (line_total - discount)
            lines.append((
                f"L{line_seq:09d}", oid, v[0], v[1],
                qty, unit_price, line_total, discount,
                "OPEN" if status in ("CREATED","CONFIRMED") else "FULFILLED" if status != "CANCELED" else "CANCELED"
            ))

        tax = round(order_subtotal * random.uniform(0.0, 0.095), 2)
        ship_cost = round(random.choice([0, 5.99, 9.99, 14.99]), 2) if status != "CANCELED" else 0.0
        order_total = round(order_subtotal + tax + ship_cost, 2)

        orders.append((
            oid, cust[0], chan[0], cust[3],
            order_dt.isoformat(), status, currency,
            round(order_subtotal,2), tax, ship_cost, order_total
        ))

        # payments
        if status != "CANCELED":
            pay_seq += 1
            payments.append((
                f"PAY{pay_seq:09d}", oid,
                random.choice(PAY_METHODS),
                order_total, currency,
                (order_dt + timedelta(seconds=random.randint(5, 300))).isoformat(),
                "CAPTURED"
            ))
        elif random.random() < 0.4:
            # canceled with refunded payment
            pay_seq += 1
            payments.append((
                f"PAY{pay_seq:09d}", oid,
                random.choice(PAY_METHODS),
                order_total, currency,
                (order_dt + timedelta(seconds=random.randint(5, 300))).isoformat(),
                "REFUNDED"
            ))

        # shipments
        if status in ("SHIPPED", "DELIVERED"):
            ship_seq += 1
            shipped_at = order_dt + timedelta(hours=random.randint(8, 72))
            promised_delivery = shipped_at + timedelta(days=random.randint(2, 7))
            actual_delivery   = shipped_at + timedelta(days=random.randint(2, 11)) if status == "DELIVERED" else None
            sla_breach = (actual_delivery and actual_delivery > promised_delivery)
            ship_status = "DELIVERED" if status == "DELIVERED" else "IN_TRANSIT"
            if random.random() < 0.04:
                ship_status = "EXCEPTION"
            shipments.append((
                f"S{ship_seq:08d}", oid,
                random.choice(["UPS","FEDEX","USPS","DHL","ARAMEX"]),
                shipped_at.isoformat(),
                promised_delivery.isoformat(),
                actual_delivery.isoformat() if actual_delivery else None,
                ship_status,
                int(bool(sla_breach))
            ))

        # returns (~12% of delivered orders)
        if status == "DELIVERED" and random.random() < 0.12:
            ret_seq += 1
            return_dt = order_dt + timedelta(days=random.randint(7, 45))
            returns.append((
                f"R{ret_seq:07d}", oid,
                return_dt.isoformat(),
                random.choice(RETURN_REASONS),
                round(order_total * random.uniform(0.2, 1.0), 2),
                currency,
                random.choice(["RECEIVED","INSPECTED","REFUNDED","REJECTED"])
            ))

    write_csv("orders.csv",
        ["order_id","customer_id","channel_code","region_code",
         "order_timestamp","order_status","currency_code",
         "subtotal_amount","tax_amount","shipping_amount","order_total_amount"], orders)

    write_csv("order_lines.csv",
        ["order_line_id","order_id","variant_id","product_id",
         "quantity","unit_price_amount","line_amount","discount_amount","line_status"], lines)

    write_csv("shipments.csv",
        ["shipment_id","order_id","carrier","shipped_at",
         "promised_delivery_at","actual_delivery_at","shipment_status","sla_breach_flag"], shipments)

    write_csv("returns.csv",
        ["return_id","order_id","return_timestamp","return_reason",
         "refund_amount","currency_code","return_status"], returns)

    write_csv("payments.csv",
        ["payment_id","order_id","payment_method","amount",
         "currency_code","captured_at","payment_status"], payments)

    return orders, lines, shipments, returns, payments


def gen_channels():
    rows = [(c[0], c[1], "ACTIVE") for c in CHANNELS]
    write_csv("channels.csv", ["channel_code","channel_name","status"], rows)

def gen_regions():
    rows = [(r[0], r[1]) for r in REGIONS]
    write_csv("regions.csv", ["region_code","region_name"], rows)


# ---------- main ----------

PRODUCTS_CACHE = []  # set after gen_products

def main():
    print("Generating synthetic retail/apparel OMS data...")
    gen_regions()
    gen_channels()
    gen_brands()
    products = gen_products(250)
    PRODUCTS_CACHE.extend(products)
    variants = gen_variants(products)
    customers = gen_customers(8000)
    gen_orders(customers, variants, n=18000)
    print("Done.")

if __name__ == "__main__":
    main()
