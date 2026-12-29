# Databricks notebook source
# MAGIC %md
# MAGIC # 5. Data quality gate
# MAGIC Runs every check, writes all results to `ops.quality_results`, then fails the task if any
# MAGIC check marked `fail` did not pass. Results are saved before failing, so the operations
# MAGIC dashboard shows what went wrong.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
dbutils.widgets.text("trainee", "08")
dbutils.widgets.text("top_n", "5")
dbutils.widgets.text("max_orphan_pct", "5")
dbutils.widgets.text("job_run_id", "manual")

catalog = dbutils.widgets.get("catalog")
prefix = dbutils.widgets.get("schema_prefix")
trainee = dbutils.widgets.get("trainee")
top_n = int(dbutils.widgets.get("top_n"))
max_orphan_pct = float(dbutils.widgets.get("max_orphan_pct"))
job_run_id = dbutils.widgets.get("job_run_id")

bronze, silver, gold, ops = (f"{catalog}.{prefix}{s}" for s in ("bronze", "silver", "gold", "ops"))

# COMMAND ----------

# The gate compares Gold with Silver. Gold is filtered for each reader, so the person
# running the job must be allowed to see every row, or the counts can never match.
if not spark.sql(f"SELECT is_account_group_member('t{trainee}_admins') AS ok").first()["ok"]:
    raise PermissionError(
        f"You are not in t{trainee}_admins, so Gold is row-filtered for you and the checks would be wrong. "
        "Add yourself back to the group, wait two minutes and repair this task.")

# COMMAND ----------

# name: (severity, SQL returning one number, comparison, limit)
CHECKS = {
    "gold_fact_not_empty": ("fail", f"SELECT count(*) FROM {gold}.fct_returns", ">", 0),
    "gold_fact_unique_key": ("fail", f"SELECT count(*) - count(DISTINCT return_id) FROM {gold}.fct_returns", "=", 0),
    "bronze_equals_silver_plus_quarantine": ("fail", f"""
        SELECT (SELECT count(*) FROM {bronze}.store_returns)
             - (SELECT count(*) FROM {silver}.returns)
             - (SELECT count(*) FROM {ops}.quarantine_returns)""", "=", 0),
    "gold_equals_silver": ("fail", f"""
        SELECT (SELECT count(*) FROM {gold}.fct_returns) - (SELECT count(*) FROM {silver}.returns)""", "=", 0),
    "every_store_in_dimension": ("fail", f"""
        SELECT count(*) FROM {gold}.fct_returns f LEFT ANTI JOIN {gold}.dim_store d ON f.store_key = d.store_key""", "=", 0),
    "every_item_in_dimension": ("fail", f"""
        SELECT count(*) FROM {gold}.fct_returns f LEFT ANTI JOIN {gold}.dim_item d ON f.item_key = d.item_key""", "=", 0),
    "every_reason_version_in_dimension": ("fail", f"""
        SELECT count(*) FROM {gold}.fct_returns f
        LEFT ANTI JOIN {gold}.dim_reason d ON f.reason_version_key = d.reason_version_key""", "=", 0),
    "every_customer_in_dimension": ("fail", f"""
        SELECT count(*) FROM {gold}.fct_returns f
        LEFT ANTI JOIN {gold}.dim_customer d ON f.customer_token = d.customer_token""", "=", 0),
    "reason_valid_at_return_time": ("fail", f"""
        SELECT count(*) FROM {gold}.fct_returns f JOIN {gold}.dim_reason d ON f.reason_version_key = d.reason_version_key
        WHERE d.reason_key <> -1 AND NOT (f.return_date >= CAST(d.valid_from AS DATE)
              AND (d.valid_to IS NULL OR f.return_date < CAST(d.valid_to AS DATE)))""", "=", 0),
    "metric_view_matches_fact": ("fail", f"""
        SELECT abs((SELECT MEASURE(return_value) FROM {gold}.mv_returns)
                 - (SELECT sum(return_amount) FROM {gold}.fct_returns))""", "=", 0),
    "refund_mix_matches_silver": ("fail", f"""
        SELECT abs((SELECT MEASURE(total_refunded) FROM {gold}.mv_refund_mix)
                 - (SELECT sum(coalesce(refunded_cash, 0) + coalesce(reversed_charge, 0) + coalesce(store_credit, 0))
                    FROM {silver}.returns))""", "=", 0),
    "restricted_columns_without_mask": ("fail", f"""
        SELECT count(*) FROM {catalog}.information_schema.column_tags t
        LEFT ANTI JOIN {catalog}.information_schema.column_masks m
          ON m.table_schema = t.schema_name AND m.table_name = t.table_name AND m.column_name = t.column_name
        WHERE t.schema_name = '{prefix}gold' AND t.tag_name = 'returns_sensitivity' AND t.tag_value = 'restricted'""", "=", 0),
    "restricted_columns_tagged": ("fail", f"""
        SELECT count(*) FROM {catalog}.information_schema.column_tags
        WHERE schema_name = '{prefix}gold' AND tag_name = 'returns_sensitivity' AND tag_value = 'restricted'""", ">=", 8),
    "visual_data_prep_rows_per_category": ("fail", f"""
        SELECT coalesce(max(n), 0) FROM (SELECT count(*) AS n FROM {gold}.vdp_top_return_reasons GROUP BY item_category)""", "<=", top_n),
    "orphan_return_pct": ("fail", f"""
        SELECT round(100.0 * count_if(is_orphan_return) / count(*), 2) FROM {gold}.fct_returns""", "<=", max_orphan_pct),
    "quarantine_pct": ("warn", f"""
        SELECT round(100.0 * (SELECT count(*) FROM {ops}.quarantine_returns) / (SELECT count(*) FROM {bronze}.store_returns), 2)""", "<=", 5),
    "unknown_store_pct": ("warn", f"""
        SELECT round(100.0 * count_if(store_key = -1) / count(*), 2) FROM {gold}.fct_returns""", "<=", 5),
}

COMPARE = {"=": lambda a, b: a == b, ">": lambda a, b: a > b, ">=": lambda a, b: a >= b, "<=": lambda a, b: a <= b}

# COMMAND ----------

results = []
for name, (severity, query, op, limit) in CHECKS.items():
    try:
        value = spark.sql(query).first()[0]
        value = float(value) if value is not None else None
        passed = value is not None and COMPARE[op](value, float(limit))
        detail = ""
    except Exception as e:
        value, passed, detail = None, False, str(e)[:500]
    results.append((job_run_id, name, severity, "PASS" if passed else severity.upper(), value, f"{op} {limit}", detail))
    print(f"{'PASS' if passed else severity.upper():5} {name}: {value} (expected {op} {limit}) {detail[:120]}")

# COMMAND ----------

spark.sql(f"""
CREATE TABLE IF NOT EXISTS {ops}.quality_results (
  job_run_id STRING, check_name STRING, severity STRING, status STRING,
  observed_value DOUBLE, expected STRING, detail STRING, checked_at TIMESTAMP
) COMMENT 'One row per check and run of the quality gate'
""")
(spark.createDataFrame(results, "job_run_id STRING, check_name STRING, severity STRING, status STRING, observed_value DOUBLE, expected STRING, detail STRING")
 .selectExpr("*", "current_timestamp() AS checked_at")
 .write.mode("append").saveAsTable(f"{ops}.quality_results"))

failed = [r[1] for r in results if r[3] == "FAIL"]
if failed:
    raise AssertionError("Quality gate failed: " + ", ".join(failed))
print("Quality gate passed")
