# Databricks notebook source
# MAGIC %md
# MAGIC # 6. Collect run history
# MAGIC System tables can lag by some hours, and Free Edition may not show all of them. This notebook
# MAGIC 1. records which system tables this workspace can read,
# MAGIC 2. copies job and task runs from the Jobs API into the ops schema, failed and repaired runs included,
# MAGIC 3. creates two views over the pipeline event log.

# COMMAND ----------

dbutils.widgets.text("catalog", "meridian_t08_dev")
dbutils.widgets.text("schema_prefix", "")
dbutils.widgets.text("main_job_id", "")
catalog = dbutils.widgets.get("catalog")
ops = f"{catalog}.{dbutils.widgets.get('schema_prefix')}ops"
main_job_id = int(dbutils.widgets.get("main_job_id"))

# COMMAND ----------

SYSTEM_TABLES = {
    "system.lakeflow.jobs": "Job names",
    "system.lakeflow.job_run_timeline": "Did the last run succeed?",
    "system.lakeflow.job_task_run_timeline": "Which task is slowest?",
    "system.lakeflow.pipeline_update_timeline": "How long do pipeline updates take?",
    "system.billing.usage": "What consumes compute?",
    "system.query.history": "Which queries are slow?",
    "system.access.table_lineage": "Where does Gold data come from?",
}
access = []
for table, question in SYSTEM_TABLES.items():
    try:
        rows = spark.sql(f"SELECT 1 FROM {table} LIMIT 1").count()
        access.append((table, question, True, "readable" if rows else "readable but empty"))
    except Exception as e:
        access.append((table, question, False, str(e).split("\n")[0][:300]))

(spark.createDataFrame(access, "table_name STRING, question STRING, is_readable BOOLEAN, note STRING")
 .selectExpr("*", "current_timestamp() AS checked_at")
 .write.mode("overwrite").option("overwriteSchema", "true").saveAsTable(f"{ops}.system_table_access"))
display(spark.table(f"{ops}.system_table_access"))

# COMMAND ----------

from datetime import datetime, timezone
from databricks.sdk import WorkspaceClient

def when(ms):
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc) if ms else None

def seconds(start, end):
    return round((end - start) / 1000, 1) if start and end else None

def outcome(state):
    if state is None:
        return "UNKNOWN"
    if state.result_state:
        return state.result_state.value
    return state.life_cycle_state.value if state.life_cycle_state else "UNKNOWN"

runs, tasks = [], []
for run in WorkspaceClient().jobs.list_runs(job_id=main_job_id, expand_tasks=True):
    repairs = len(run.repair_history or [])
    repaired = max(repairs - 1, 0) if repairs else 0  # the first entry is the original attempt
    runs.append((str(run.run_id), run.run_name, outcome(run.state), run.trigger.value if run.trigger else None,
                 repaired, when(run.start_time), when(run.end_time), seconds(run.start_time, run.end_time)))
    for t in run.tasks or []:
        tasks.append((str(run.run_id), t.task_key, int(t.attempt_number or 0), outcome(t.state),
                      when(t.start_time), when(t.end_time), seconds(t.start_time, t.end_time),
                      (t.state.state_message or "")[:500] if t.state else ""))

run_schema = "run_id STRING, job_name STRING, result STRING, trigger_type STRING, repairs INT, started_at TIMESTAMP, ended_at TIMESTAMP, duration_seconds DOUBLE"
task_schema = "run_id STRING, task_key STRING, attempt INT, result STRING, started_at TIMESTAMP, ended_at TIMESTAMP, duration_seconds DOUBLE, message STRING"
spark.createDataFrame(runs, run_schema).write.mode("overwrite").option("overwriteSchema", "true").saveAsTable(f"{ops}.job_run_history")
spark.createDataFrame(tasks, task_schema).write.mode("overwrite").option("overwriteSchema", "true").saveAsTable(f"{ops}.task_run_history")
print(f"{len(runs)} job runs and {len(tasks)} task runs copied")

# COMMAND ----------

spark.sql(f"""
CREATE OR REPLACE VIEW {ops}.v_expectation_results
COMMENT 'Pipeline expectations: passed and failed records per update'
AS
SELECT update_id, max(event_time) AS event_time, e.dataset AS dataset, e.name AS expectation,
       sum(e.passed_records) AS passed_records, sum(e.failed_records) AS failed_records
FROM (
  SELECT origin.update_id AS update_id, timestamp AS event_time,
         explode(from_json(details:flow_progress.data_quality.expectations,
           'ARRAY<STRUCT<name: STRING, dataset: STRING, passed_records: BIGINT, failed_records: BIGINT>>')) AS e
  FROM {ops}.pipeline_event_log
  WHERE event_type = 'flow_progress'
)
GROUP BY update_id, e.dataset, e.name
""")

spark.sql(f"""
CREATE OR REPLACE VIEW {ops}.v_pipeline_updates
COMMENT 'Pipeline updates with final state and duration'
AS
SELECT origin.update_id AS update_id,
       min(timestamp) AS started_at,
       max(timestamp) AS ended_at,
       timestampdiff(SECOND, min(timestamp), max(timestamp)) AS duration_seconds,
       max_by(details:update_progress.state::STRING, timestamp) AS final_state
FROM {ops}.pipeline_event_log
WHERE event_type = 'update_progress' AND origin.update_id IS NOT NULL
GROUP BY origin.update_id
""")
display(spark.sql(f"SELECT * FROM {ops}.v_expectation_results ORDER BY event_time DESC, dataset, expectation"))
