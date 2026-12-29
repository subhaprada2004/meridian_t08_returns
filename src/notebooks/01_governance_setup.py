# Databricks notebook source
# MAGIC %md
# MAGIC # 1. Governance setup
# MAGIC Creates everything the Gold tables depend on, so it must run before the pipeline:
# MAGIC the entitlement table, the row filter, the three column masks, the pseudonym salt
# MAGIC and the consumer grants. Safe to run again.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
dbutils.widgets.text("trainee", "08")

catalog = dbutils.widgets.get("catalog")
prefix = dbutils.widgets.get("schema_prefix")
trainee = dbutils.widgets.get("trainee")

gov = f"{catalog}.{prefix}gov"
gold = f"{catalog}.{prefix}gold"
ADMINS = f"t{trainee}_admins"
PII_READERS = f"t{trainee}_pii_readers"
ANALYSTS = f"t{trainee}_analysts"

# COMMAND ----------

# MAGIC %md
# MAGIC ## Entitlements: who may see which store state
# MAGIC One principal can have many rows, so one person can hold several states. `*` means every state.

# COMMAND ----------

spark.sql(f"""
CREATE TABLE IF NOT EXISTS {gov}.store_state_entitlements (
  principal_type STRING COMMENT 'USER or GROUP',
  principal STRING COMMENT 'Email address or account group name',
  state_code STRING COMMENT 'Two-letter store state, or * for all states'
) COMMENT 'Row-level security mapping: which principal may see which store state'
""")

# First run only: give the current user two states, which take effect when they are not in the admin group
spark.sql(f"""
INSERT INTO {gov}.store_state_entitlements
SELECT 'USER', current_user(), state_code
FROM (SELECT explode(array('TN', 'GA')) AS state_code)
WHERE NOT EXISTS (SELECT 1 FROM {gov}.store_state_entitlements)
""")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Row filter

# COMMAND ----------

spark.sql(f"""
CREATE OR REPLACE FUNCTION {gov}.store_state_filter(p_state STRING)
RETURNS BOOLEAN
COMMENT 'Admins see all rows. Everyone else sees only the states listed for them.'
RETURN is_account_group_member('{ADMINS}')
  OR EXISTS (
    SELECT 1 FROM {gov}.store_state_entitlements e
    WHERE (e.state_code = p_state OR e.state_code = '*')
      AND (
        (e.principal_type = 'USER' AND lower(e.principal) = lower(session_user()))
        OR (e.principal_type = 'GROUP' AND is_account_group_member(e.principal))
      )
  )
""")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Column masks
# MAGIC | Reader | Customer key | Customer name | Refund amounts |
# MAGIC |---|---|---|---|
# MAGIC | tNN_pii_readers | full | full | full |
# MAGIC | tNN_analysts | last two digits | initials | empty |
# MAGIC | everyone else, admins included | REDACTED | REDACTED | empty |

# COMMAND ----------

spark.sql(f"""
CREATE OR REPLACE FUNCTION {gov}.mask_customer_key(p_key STRING)
RETURNS STRING
COMMENT 'Full for PII readers, last two digits for analysts, redacted for others'
RETURN CASE
  WHEN p_key IS NULL THEN NULL
  WHEN is_account_group_member('{PII_READERS}') THEN p_key
  WHEN is_account_group_member('{ANALYSTS}') THEN concat('*****', right(p_key, 2))
  ELSE 'REDACTED'
END
""")

spark.sql(f"""
CREATE OR REPLACE FUNCTION {gov}.mask_customer_name(p_name STRING)
RETURNS STRING
COMMENT 'Full for PII readers, initials for analysts, redacted for others'
RETURN CASE
  WHEN p_name IS NULL THEN NULL
  WHEN is_account_group_member('{PII_READERS}') THEN p_name
  WHEN is_account_group_member('{ANALYSTS}')
    THEN array_join(transform(split(trim(p_name), ' +'), w -> concat(left(w, 1), '***')), ' ')
  ELSE 'REDACTED'
END
""")

spark.sql(f"""
CREATE OR REPLACE FUNCTION {gov}.mask_refund_amount(p_amount DECIMAL(9,2))
RETURNS DECIMAL(9,2)
COMMENT 'Full for PII readers, empty for everyone else'
RETURN CASE WHEN is_account_group_member('{PII_READERS}') THEN p_amount END
""")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Pseudonym salt
# MAGIC Created once and never changed, otherwise every customer token would change.

# COMMAND ----------

spark.sql(f"""
CREATE TABLE IF NOT EXISTS {gov}.pseudonym_salt (salt STRING COMMENT 'Secret text mixed into customer tokens')
COMMENT 'One row. Never grant access to this table.'
""")
if spark.table(f"{gov}.pseudonym_salt").count() == 0:
    spark.sql(f"INSERT INTO {gov}.pseudonym_salt SELECT uuid()")
assert spark.table(f"{gov}.pseudonym_salt").count() == 1, "pseudonym_salt must hold exactly one row"

# COMMAND ----------

# MAGIC %md
# MAGIC ## Consumer access: Gold only

# COMMAND ----------

for group in (ANALYSTS, PII_READERS):
    try:
        spark.sql(f"GRANT USE CATALOG ON CATALOG {catalog} TO `{group}`")
        spark.sql(f"GRANT USE SCHEMA, SELECT ON SCHEMA {gold} TO `{group}`")
    except Exception as e:
        raise RuntimeError(
            f"Could not grant Gold access to {group}. Create the groups {ADMINS}, {PII_READERS} and "
            f"{ANALYSTS} first (Settings > Identity and access > Groups), then run this task again."
        ) from e

display(spark.sql(f"SELECT * FROM {gov}.store_state_entitlements"))
