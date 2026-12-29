# Databricks notebook source
# MAGIC %md
# MAGIC # 2. Landing simulator
# MAGIC Plays the part of the source system: writes one numbered batch of CSV files into the volume.
# MAGIC
# MAGIC * **Fact slices by return date.** Batch 1 = 1998, batch 2 = 1999 and so on to batch 6 = 2003, so batches never overlap.
# MAGIC * **Customer cohort.** One customer in twelve is kept, with all of their returns. Taking random
# MAGIC   rows instead would break up each customer's history and hide the frequent returners.
# MAGIC * **Dimensions** land once, in batch 1. Only revised reasons land again, in batches 2 and 3.
# MAGIC * **Bad rows are added, never swapped in**, so the genuine figures stay correct.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
dbutils.widgets.text("source_schema", "samples.tpcds_sf1")
dbutils.widgets.text("batch_number", "auto")
dbutils.widgets.text("rows_per_batch", "5000")

catalog = dbutils.widgets.get("catalog")
prefix = dbutils.widgets.get("schema_prefix")
source = dbutils.widgets.get("source_schema")
batch_param = dbutils.widgets.get("batch_number").strip().lower()
rows_per_batch = int(dbutils.widgets.get("rows_per_batch"))

landing = f"/Volumes/{catalog}/{prefix}landing/raw_files"
log_table = f"{catalog}.{prefix}ops.landing_log"

FIRST_YEAR, LAST_BATCH, COHORT = 1998, 6, 12

# COMMAND ----------

from pyspark.sql import functions as F

spark.sql(f"""
CREATE TABLE IF NOT EXISTS {log_table} (
  batch_number INT, entity STRING, rows_landed BIGINT, null_keys BIGINT,
  duplicates BIGINT, invalid_values BIGINT, orphans BIGINT, landed_at TIMESTAMP
) COMMENT 'What the simulator wrote, per batch and entity'
""")

last_landed = spark.sql(f"SELECT coalesce(max(batch_number), 0) AS b FROM {log_table}").first()["b"]
batch = last_landed + 1 if batch_param == "auto" else int(batch_param)

if batch > LAST_BATCH:
    dbutils.notebook.exit(f"No more source data: all {LAST_BATCH} batches are landed")
if batch < 1:
    raise ValueError("batch_number must be auto or 1 to 6")
if batch <= last_landed:
    dbutils.notebook.exit(f"Batch {batch} is already landed, nothing to do")
if batch != last_landed + 1:
    raise ValueError(f"Batches must land in order. The next one is {last_landed + 1}.")

year = FIRST_YEAR + batch - 1
folder = f"batch_{batch:03d}"
print(f"Landing batch {batch}: returns dated {year}")

# COMMAND ----------

RETURN_COLUMNS = [
    "sr_returned_date_sk", "sr_return_time_sk", "sr_item_sk", "sr_customer_sk", "sr_store_sk",
    "sr_reason_sk", "sr_ticket_number", "sr_return_quantity", "sr_return_amt", "sr_return_tax",
    "sr_return_amt_inc_tax", "sr_fee", "sr_return_ship_cost", "sr_refunded_cash",
    "sr_reversed_charge", "sr_store_credit", "sr_net_loss",
]

def write(df, entity, counts=(0, 0, 0, 0)):
    path = f"{landing}/{entity}/{folder}"
    df.coalesce(1).write.mode("overwrite").option("header", True).csv(path)
    n = spark.read.option("header", True).csv(path).count()
    spark.sql(f"""INSERT INTO {log_table} VALUES
        ({batch}, '{entity}', {n}, {counts[0]}, {counts[1]}, {counts[2]}, {counts[3]}, current_timestamp())""")
    print(f"{entity}: {n} rows")

# TPC-DS date keys are Julian day numbers, 2415021 = 1900-01-01
def date_sk(d):
    return F.expr(f"datediff(DATE'{d}', DATE'1900-01-01') + 2415021")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Dimensions

# COMMAND ----------

# New wording for a few reasons. Reasons 1 and 2 change twice, so they end with three versions.
REASON_CHANGES = {
    2: ("1999-07-01 00:00:00", {1: "Damaged in transit", 2: "Faulty on first use", 3: "Delivered late"}),
    3: ("2000-07-01 00:00:00", {1: "Damaged in transit - carrier claim", 2: "Faulty within warranty", 4: "Wrong item sent"}),
}

reason = spark.table(f"{source}.reason").select(
    "r_reason_sk", "r_reason_id", F.trim("r_reason_desc").alias("r_reason_desc"))

if batch == 1:
    write(reason.withColumn("effective_from", F.lit("1900-01-01 00:00:00")), "reason")

    # Every store in the 1 GB TPC-DS sample is in one state, which would make a row
    # filter on state impossible to demonstrate. When that is the case, each store
    # business id is given one of four states. The original state is landed as well.
    stores = spark.table(f"{source}.store").select("s_store_sk", "s_store_id", "s_store_name", "s_city", "s_state")
    if stores.select("s_state").distinct().count() >= 2:
        stores = stores.withColumn("s_assigned_state", F.col("s_state"))
        print("Source stores cover several states: original states kept")
    else:
        stores = stores.withColumn("s_assigned_state", F.expr(
            "element_at(array('TN', 'GA', 'TX', 'OH'), "
            "CAST(pmod(dense_rank() OVER (ORDER BY s_store_id) - 1, 4) + 1 AS INT))"))
        print("Source stores are all in one state: demonstration states assigned")
    write(stores, "store")

    write(spark.table(f"{source}.item").select(
        "i_item_sk", "i_item_id", "i_product_name", "i_brand", "i_class", "i_category"), "item")

    write(spark.table(f"{source}.customer").where(f"pmod(c_customer_sk, {COHORT}) = 0").select(
        "c_customer_sk", "c_customer_id", "c_first_name", "c_last_name", "c_preferred_cust_flag"), "customer")

elif batch in REASON_CHANGES:
    effective, wording = REASON_CHANGES[batch]
    new_text = F.create_map(*[F.lit(x) for pair in wording.items() for x in pair])
    changed = (reason.where(F.col("r_reason_sk").isin(list(wording)))
               .withColumn("r_reason_desc", new_text[F.col("r_reason_sk").cast("int")])
               .withColumn("effective_from", F.lit(effective)))
    write(changed, "reason")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Returns and the matching sales

# COMMAND ----------

genuine = (
    spark.table(f"{source}.store_returns").select(*RETURN_COLUMNS)
    .where(F.col("sr_returned_date_sk").between(date_sk(f"{year}-01-01"), date_sk(f"{year}-12-31")))
    # rows without a customer are kept in the same proportion
    .where(f"pmod(coalesce(sr_customer_sk, sr_ticket_number), {COHORT}) = 0")
    .orderBy("sr_ticket_number", "sr_item_sk")
    .limit(rows_per_batch)
)

# Lookup: only the sale lines these returns refer to
sales = (
    spark.table(f"{source}.store_sales").alias("s")
    .join(genuine.select("sr_ticket_number", "sr_item_sk").alias("r"),
          F.expr("s.ss_ticket_number = r.sr_ticket_number AND s.ss_item_sk = r.sr_item_sk"), "left_semi")
    .select("ss_ticket_number", "ss_item_sk", "ss_sold_date_sk", "ss_quantity", "ss_net_paid")
)

# COMMAND ----------

# Bad rows are copies of genuine rows, chosen in a fixed order so that a repeat gives the same result
text = genuine.select(*[F.col(c).cast("string").alias(c) for c in RETURN_COLUMNS])
ranked = text.withColumn("_n", F.expr(
    f"row_number() OVER (ORDER BY xxhash64(sr_ticket_number, sr_item_sk, {batch}))"))

null_keys = ranked.where("_n BETWEEN 1 AND 20").withColumn("sr_ticket_number", F.lit(None).cast("string"))
duplicates = ranked.where("_n BETWEEN 21 AND 45")
invalid_values = (
    ranked.where("_n BETWEEN 46 AND 65")
    .withColumn("sr_return_quantity", F.expr("CASE WHEN _n <= 55 THEN '-5' ELSE sr_return_quantity END"))
    .withColumn("sr_return_amt", F.expr("CASE WHEN _n > 55 THEN 'N/A' ELSE sr_return_amt END"))
)
# Orphans are valid rows whose ticket was never sold. TPC-DS has none of its own.
orphans = ranked.where("_n BETWEEN 66 AND 105").withColumn(
    "sr_ticket_number", F.expr("CAST(CAST(sr_ticket_number AS BIGINT) + 900000000 AS STRING)"))

landed = text
for bad in (null_keys, duplicates, invalid_values, orphans):
    landed = landed.unionByName(bad.drop("_n"))

counts = tuple(df.count() for df in (null_keys, duplicates, invalid_values, orphans))

# Sales first: if the task stops half way, no return can be loaded without its sale
write(sales, "store_sales_lookup")
write(landed, "store_returns", counts)

# COMMAND ----------

display(spark.sql(f"SELECT * FROM {log_table} ORDER BY batch_number, entity"))
