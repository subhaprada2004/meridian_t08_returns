# Databricks notebook source
# MAGIC %md
# MAGIC # Stand-in for the visual data prep
# MAGIC Answers the same question in SQL so that the first job run has something to run.
# MAGIC **This does not count as the Lakeflow Designer feature.** Build the canvas by following
# MAGIC step 7 of MANUAL_STEPS.md, then point the `vdp_notebook` variable at the exported file.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
dbutils.widgets.text("top_n", "5")
catalog = dbutils.widgets.get("catalog")
prefix = dbutils.widgets.get("schema_prefix")
top_n = int(dbutils.widgets.get("top_n"))

spark.sql(f"""
CREATE OR REPLACE TABLE {catalog}.{prefix}gold.vdp_top_return_reasons
COMMENT 'Top return reasons in each item category. Grain: one row per category and rank.'
AS
SELECT item_category, reason_rank, reason_description, return_count, return_value
FROM (
  SELECT *, row_number() OVER (
    PARTITION BY item_category ORDER BY return_count DESC, return_value DESC, reason_description) AS reason_rank
  FROM (
    SELECT i.item_category, r.reason_description,
           count(*) AS return_count, sum(r.return_amount) AS return_value
    FROM {catalog}.{prefix}silver.returns_conformed r
    JOIN {catalog}.{prefix}silver.item i ON r.item_key = i.item_key
    WHERE r.reason_description IS NOT NULL
    GROUP BY i.item_category, r.reason_description
  )
)
WHERE reason_rank <= {top_n}
""")
display(spark.sql(f"SELECT * FROM {catalog}.{prefix}gold.vdp_top_return_reasons ORDER BY item_category, reason_rank"))
