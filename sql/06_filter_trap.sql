-- Phase 4, step 7: is a table built from a row-filtered table silently filtered?
USE CATALOG meridian_t08;

-- 1. Leave t08_admins, wait two minutes, then run this. It copies the filtered fact.
CREATE OR REPLACE TABLE ops.filter_trap AS SELECT * FROM gold.fct_returns;

-- 2. Still outside t08_admins, refresh the pipeline from your terminal:
--      databricks bundle run meridian_pipeline -t prod

-- 3. Join t08_admins again, wait two minutes, then run this.
--    filter_trap is too small: it kept only the rows its creator could see, and nothing warned about it.
--    fct_returns equals Silver although it was refreshed by a restricted owner, because Gold reads Silver.
SELECT (SELECT count(*) FROM silver.returns) AS silver_rows,
       (SELECT count(*) FROM gold.fct_returns) AS gold_rows,
       (SELECT count(*) FROM ops.filter_trap) AS copy_of_filtered_table;

DROP TABLE ops.filter_trap;
