"""Create a local MySQL 8 import from the original, unpacked Zippto v1.1 files."""
import csv
import json
import sys
from pathlib import Path
from itertools import islice

TABLES = {
    "orders": """CREATE TABLE raw_orders (
raw_id INT AUTO_INCREMENT,
`order_id` VARCHAR(40),
`customer_id` VARCHAR(40),
`store_id` VARCHAR(40),
`rider_id` VARCHAR(40),
`city` VARCHAR(40),
`created_at` VARCHAR(40),
`source_system` VARCHAR(40),
`status` VARCHAR(40),
`gmv` DECIMAL(12,2),
`discount` DECIMAL(12,2),
`delivery_fee` DECIMAL(12,2),
`promo_code` VARCHAR(40),
`promised_minutes` DECIMAL(6,1),
`delivered_minutes` DECIMAL(6,1),
`is_test` VARCHAR(40),
PRIMARY KEY (`raw_id`), INDEX (order_id));""",
    "customers": """CREATE TABLE raw_customers (
`customer_id` VARCHAR(40),
`city` VARCHAR(40),
`signup_date` VARCHAR(40),
PRIMARY KEY (`customer_id`));""",
    "stores": """CREATE TABLE raw_stores (
`store_id` VARCHAR(40),
`city` VARCHAR(40),
`night_enabled` VARCHAR(40),
PRIMARY KEY (`store_id`));""",
    "riders": """CREATE TABLE raw_riders (
`rider_id` VARCHAR(40),
`city` VARCHAR(40),
PRIMARY KEY (`rider_id`));""",
    "experiment_assignment": """CREATE TABLE raw_experiment_assignment (
`customer_id` VARCHAR(40),
`experiment_group` VARCHAR(40),
`assigned_at` VARCHAR(40),
PRIMARY KEY (`customer_id`));""",
    "cost_rider_by_hour": """CREATE TABLE raw_cost_rider_by_hour (
`hour` TINYINT,
`rider_cost_per_order` DECIMAL(12,2),
PRIMARY KEY (`hour`));""",
    "costs": """CREATE TABLE raw_costs (goods_rate DECIMAL(5,4), packaging DECIMAL(8,2), store_night DECIMAL(10,2));""",
}


def literal(value):
    if value == "":
        return "NULL"
    if any(x in value for x in ("'", "\\", "\x00", "\n", "\r")):
        return "CONVERT(0x" + value.encode("utf-8").hex() + " USING utf8mb4)"
    return "'" + value + "'"


def generate(root, out):
    print("-- MySQL 8. Run once on a fresh schema. No local file permissions needed.", file=out)
    print("CREATE DATABASE zippto_v11 CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;", file=out)
    print("USE zippto_v11;\n", file=out)
    for table, ddl in TABLES.items():
        print(ddl, file=out)
        if table == "costs":
            costs = json.loads((root / "cost_sheet.json").read_text(encoding="utf-8-sig"))
            rate = float(costs["gross_margin_on_goods"])
            pack = float(costs["packaging_cost_per_order"])
            store = float(costs["night_store_cost_per_store_per_night_inr"])
            if (rate, pack, store) != (0.22, 7, 2300):
                raise ValueError("Unexpected v1.1 cost sheet")
            print(f"INSERT INTO raw_costs VALUES ({rate},{pack},{store});", file=out)
            continue
        with (root / (table + ".csv")).open(encoding="utf-8-sig", newline="") as source:
            rows = csv.reader(source)
            fields = next(rows)
            expected = [line.split("`")[1] for line in ddl.splitlines() if line.startswith("`")]
            if fields != expected:
                raise ValueError("Unexpected header in " + table)
            columns = ",".join("`" + name + "`" for name in fields)
            print("START TRANSACTION;", file=out)
            while True:
                batch = list(islice(rows, 500))
                if not batch:
                    break
                if any(len(row) != len(fields) for row in batch):
                    raise ValueError("Unexpected column count in " + table)
                print(f"INSERT INTO raw_{table} ({columns}) VALUES", file=out)
                values = ["(" + ",".join(map(literal, row)) + ")" for row in batch]
                print(",\n".join(values) + ";", file=out)
            print("COMMIT;", file=out)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python prepare_import.py "path/to/private/data"')
    folder = Path(sys.argv[1]).resolve(strict=True)
    if Path(__file__).resolve().parents[1] in [folder, *folder.parents]:
        raise SystemExit("Keep the original data outside this repository.")
    target = folder / "01_import.sql"
    with target.open("x", encoding="utf-8", newline="\n") as output:
        try:
            generate(folder, output)
        except Exception:
            output.close()
            target.unlink()
            raise
    print("Private file created. Run locally in MySQL 8:", target)
