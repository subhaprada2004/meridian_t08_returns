# Databricks notebook source
# MAGIC %md
# MAGIC # 4. Apply governed tags
# MAGIC The tag policies themselves are created once by hand with `sql/02_governed_tags.sql`.
# MAGIC This task only assigns them, so it can run after every pipeline update.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
catalog = dbutils.widgets.get("catalog")
prefix = dbutils.widgets.get("schema_prefix")

SENSITIVITY, PII_TYPE, LAYER = "returns_sensitivity", "returns_pii_type", "returns_layer"

# COMMAND ----------

LAYERS = {"landing": "landing", "bronze": "bronze", "silver": "silver", "gold": "gold", "gov": "security", "ops": "operations"}
for schema, layer in LAYERS.items():
    spark.sql(f"SET TAG ON SCHEMA {catalog}.{prefix}{schema} `{LAYER}` = `{layer}`")

# COMMAND ----------

# (schema, table, column, sensitivity, type of personal data or None)
SENSITIVE = [
    ("gold", "fct_returns", "sr_customer_sk", "restricted", "customer_identifier"),
    ("gold", "fct_returns", "sr_refunded_cash", "restricted", "financial"),
    ("gold", "fct_returns", "sr_reversed_charge", "restricted", "financial"),
    ("gold", "fct_returns", "sr_store_credit", "restricted", "financial"),
    ("gold", "dim_customer", "customer_key", "restricted", "customer_identifier"),
    ("gold", "dim_customer", "customer_name", "restricted", "name"),
    ("gold", "fct_returner_risk", "sr_customer_sk", "restricted", "customer_identifier"),
    ("gold", "fct_returner_risk", "customer_name", "restricted", "name"),
    # Pseudonyms: internal, not restricted, so no mask is needed
    ("gold", "fct_returns", "customer_token", "internal", "pseudonym"),
    ("gold", "dim_customer", "customer_token", "internal", "pseudonym"),
    ("gold", "fct_returner_risk", "customer_token", "internal", "pseudonym"),
    # Upstream columns: protected by having no consumer grants
    ("silver", "customer", "first_name", "restricted", "name"),
    ("silver", "customer", "last_name", "restricted", "name"),
    ("silver", "customer", "customer_key", "restricted", "customer_identifier"),
    ("silver", "returns", "customer_key", "restricted", "customer_identifier"),
    ("silver", "returns", "refunded_cash", "restricted", "financial"),
    ("silver", "returns_conformed", "customer_key", "restricted", "customer_identifier"),
    ("silver", "returns_conformed", "refunded_cash", "restricted", "financial"),
    ("bronze", "customer", "c_first_name", "restricted", "name"),
    ("bronze", "customer", "c_last_name", "restricted", "name"),
    ("bronze", "store_returns", "sr_customer_sk", "restricted", "customer_identifier"),
    ("bronze", "store_returns", "sr_refunded_cash", "restricted", "financial"),
]
for schema, table, column, sensitivity, pii_type in SENSITIVE:
    target = f"{catalog}.{prefix}{schema}.{table}.{column}"
    spark.sql(f"SET TAG ON COLUMN {target} `{SENSITIVITY}` = `{sensitivity}`")
    spark.sql(f"SET TAG ON COLUMN {target} `{PII_TYPE}` = `{pii_type}`")
print(f"Tagged {len(LAYERS)} schemas and {len(SENSITIVE)} columns")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Audit: restricted Gold columns and their masks

# COMMAND ----------

display(spark.sql(f"""
SELECT t.table_name, t.column_name, m.mask_name,
       CASE WHEN m.mask_name IS NULL THEN 'MISSING MASK' ELSE 'OK' END AS audit_result
FROM {catalog}.information_schema.column_tags t
LEFT JOIN {catalog}.information_schema.column_masks m
  ON m.table_schema = t.schema_name AND m.table_name = t.table_name AND m.column_name = t.column_name
WHERE t.schema_name = '{prefix}gold' AND t.tag_name = '{SENSITIVITY}' AND t.tag_value = 'restricted'
ORDER BY 4, 1, 2
"""))
