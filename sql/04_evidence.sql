-- Evidence queries, by phase. Change the catalog here if you are collecting from dev.
USE CATALOG meridian_t08;

-- PHASE 1 ---------------------------------------------------------------------
LIST '/Volumes/meridian_t08/landing/raw_files/store_returns/';
SELECT * FROM ops.landing_log ORDER BY batch_number, entity;
-- Each batch comes from its own file and was ingested once
SELECT _batch_number, _source_file, min(_ingested_at) AS ingested_at, count(*) AS row_count
FROM bronze.store_returns GROUP BY ALL ORDER BY 1;
-- Delta history and time travel. Pick two version numbers from the history.
DESCRIBE HISTORY bronze.store_returns;
SELECT 'version 1' AS v, count(*) AS row_count FROM bronze.store_returns VERSION AS OF 1
UNION ALL SELECT 'latest', count(*) FROM bronze.store_returns;

-- PHASE 2 ---------------------------------------------------------------------
-- Reconciliation: difference must be 0 in every batch
SELECT b._batch_number, b.n AS bronze_rows, s.n AS silver_rows, q.n AS quarantine_rows, b.n - s.n - q.n AS difference
FROM (SELECT _batch_number, count(*) n FROM bronze.store_returns GROUP BY 1) b
JOIN (SELECT _batch_number, count(*) n FROM silver.returns GROUP BY 1) s USING (_batch_number)
JOIN (SELECT _batch_number, count(*) n FROM ops.quarantine_returns GROUP BY 1) q USING (_batch_number)
ORDER BY 1;
SELECT _batch_number, explode(failed_rules) AS rule, count(*) AS row_count FROM ops.quarantine_returns GROUP BY ALL ORDER BY 1, 2;
-- SCD Type 2: reasons 1 and 2 have three versions
SELECT * FROM silver.reason_history WHERE reason_key IN (1, 2, 3, 4) ORDER BY reason_key, __START_AT;
-- Point in time: the same reason key is reported with the wording of its day
SELECT d.reason_key, f.reason_description, min(f.return_date) AS first_used, max(f.return_date) AS last_used, count(*) AS returns
FROM gold.fct_returns f JOIN gold.dim_reason d USING (reason_version_key)
WHERE d.reason_key IN (1, 2) GROUP BY ALL ORDER BY 1, 3;

-- PHASE 3 ---------------------------------------------------------------------
-- The KPI from the metric view and from the fact table must match
SELECT (SELECT MEASURE(return_value) FROM gold.mv_returns) AS from_metric_view,
       (SELECT sum(return_amount) FROM gold.fct_returns) AS from_fact_table;

-- ADVANCED CHALLENGE 1: orphan returns, quantified -----------------------------
SELECT batch_number, count(*) AS orphan_returns, sum(return_amount) AS orphan_value, sum(net_loss) AS orphan_loss
FROM gold.fct_returns WHERE is_orphan_return GROUP BY 1 ORDER BY 1;

-- PHASE 4 ---------------------------------------------------------------------
-- Every restricted Gold column must show OK
SELECT t.table_name, t.column_name, t.tag_value, m.mask_name,
       CASE WHEN m.mask_name IS NULL THEN 'MISSING MASK' ELSE 'OK' END AS audit_result
FROM information_schema.column_tags t
LEFT JOIN information_schema.column_masks m
  ON m.table_schema = t.schema_name AND m.table_name = t.table_name AND m.column_name = t.column_name
WHERE t.schema_name = 'gold' AND t.tag_name = 'returns_sensitivity' AND t.tag_value = 'restricted'
ORDER BY 1, 2;
SELECT * FROM information_schema.row_filters WHERE table_schema = 'gold';
SHOW GRANTS ON SCHEMA gold;

-- PHASE 7 ---------------------------------------------------------------------
SELECT * FROM ops.system_table_access;
SELECT * FROM ops.v_expectation_results ORDER BY event_time DESC, dataset, expectation;
SELECT * FROM ops.quality_results WHERE status <> 'PASS' ORDER BY checked_at DESC;
