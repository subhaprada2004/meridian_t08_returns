# Databricks notebook source
# MAGIC %md
# MAGIC # 3. Metric views
# MAGIC Creates the two metric views from the YAML files in `src/metric_views`. The YAML is the
# MAGIC only place where a KPI is defined; dashboards, Genie, SQL and Power BI all read it.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
catalog = dbutils.widgets.get("catalog")
gold = f"{catalog}.{dbutils.widgets.get('schema_prefix')}gold"

# COMMAND ----------

import os

folder = os.path.abspath(os.path.join(os.getcwd(), "..", "metric_views"))
for name in ("mv_returns", "mv_refund_mix"):
    with open(os.path.join(folder, f"{name}.yml")) as f:
        definition = f.read().replace("{gold}", gold)
    spark.sql(f"CREATE OR REPLACE VIEW {gold}.{name}\nWITH METRICS\nLANGUAGE YAML\nAS $$\n{definition}\n$$")
    print("created", f"{gold}.{name}")

# COMMAND ----------

display(spark.sql(f"""
SELECT store_state, MEASURE(return_value) AS return_value, MEASURE(net_loss) AS net_loss,
       MEASURE(returns_per_store) AS returns_per_store
FROM {gold}.mv_returns GROUP BY store_state ORDER BY store_state
"""))
