-- BRONZE: append-only copies of the landed files.
-- Every column stays text exactly as it arrived. Nothing is filtered, deduplicated
-- or renamed. Three lineage columns are added: source file, ingestion time, batch.
-- STREAM read_files uses Auto Loader, so each update reads only files it has not seen.

CREATE OR REFRESH STREAMING TABLE ${bronze}.store_returns
COMMENT 'Raw store return lines, one row per line in the landed CSV files. Append-only.'
AS SELECT
  *,
  _metadata.file_path AS _source_file,
  current_timestamp() AS _ingested_at,
  CAST(regexp_extract(_metadata.file_path, 'batch_([0-9]+)', 1) AS INT) AS _batch_number
FROM STREAM read_files(
  '${landing_path}/store_returns/',
  format => 'csv',
  header => true,
  schema => 'sr_returned_date_sk STRING, sr_return_time_sk STRING, sr_item_sk STRING, sr_customer_sk STRING, sr_store_sk STRING, sr_reason_sk STRING, sr_ticket_number STRING, sr_return_quantity STRING, sr_return_amt STRING, sr_return_tax STRING, sr_return_amt_inc_tax STRING, sr_fee STRING, sr_return_ship_cost STRING, sr_refunded_cash STRING, sr_reversed_charge STRING, sr_store_credit STRING, sr_net_loss STRING',
  rescuedDataColumn => '_rescued_data'
);

CREATE OR REFRESH STREAMING TABLE ${bronze}.store_sales_lookup
COMMENT 'Raw sale lines that match the landed returns. Read-only lookup, not a reporting fact.'
AS SELECT
  *,
  _metadata.file_path AS _source_file,
  current_timestamp() AS _ingested_at,
  CAST(regexp_extract(_metadata.file_path, 'batch_([0-9]+)', 1) AS INT) AS _batch_number
FROM STREAM read_files(
  '${landing_path}/store_sales_lookup/',
  format => 'csv',
  header => true,
  schema => 'ss_ticket_number STRING, ss_item_sk STRING, ss_sold_date_sk STRING, ss_quantity STRING, ss_net_paid STRING',
  rescuedDataColumn => '_rescued_data'
);

CREATE OR REFRESH STREAMING TABLE ${bronze}.reason
COMMENT 'Raw return reasons: full list in batch 1, then only revised rows in batches 2 and 3.'
AS SELECT
  *,
  _metadata.file_path AS _source_file,
  current_timestamp() AS _ingested_at,
  CAST(regexp_extract(_metadata.file_path, 'batch_([0-9]+)', 1) AS INT) AS _batch_number
FROM STREAM read_files(
  '${landing_path}/reason/',
  format => 'csv',
  header => true,
  schema => 'r_reason_sk STRING, r_reason_id STRING, r_reason_desc STRING, effective_from STRING',
  rescuedDataColumn => '_rescued_data'
);

CREATE OR REFRESH STREAMING TABLE ${bronze}.store
COMMENT 'Raw stores, landed once in batch 1.'
AS SELECT
  *,
  _metadata.file_path AS _source_file,
  current_timestamp() AS _ingested_at,
  CAST(regexp_extract(_metadata.file_path, 'batch_([0-9]+)', 1) AS INT) AS _batch_number
FROM STREAM read_files(
  '${landing_path}/store/',
  format => 'csv',
  header => true,
  schema => 's_store_sk STRING, s_store_id STRING, s_store_name STRING, s_city STRING, s_state STRING, s_assigned_state STRING',
  rescuedDataColumn => '_rescued_data'
);

CREATE OR REFRESH STREAMING TABLE ${bronze}.item
COMMENT 'Raw items, landed once in batch 1.'
AS SELECT
  *,
  _metadata.file_path AS _source_file,
  current_timestamp() AS _ingested_at,
  CAST(regexp_extract(_metadata.file_path, 'batch_([0-9]+)', 1) AS INT) AS _batch_number
FROM STREAM read_files(
  '${landing_path}/item/',
  format => 'csv',
  header => true,
  schema => 'i_item_sk STRING, i_item_id STRING, i_product_name STRING, i_brand STRING, i_class STRING, i_category STRING',
  rescuedDataColumn => '_rescued_data'
);

CREATE OR REFRESH STREAMING TABLE ${bronze}.customer
COMMENT 'Raw customers for the project cohort, landed once in batch 1. Contains personal data: no consumer access.'
AS SELECT
  *,
  _metadata.file_path AS _source_file,
  current_timestamp() AS _ingested_at,
  CAST(regexp_extract(_metadata.file_path, 'batch_([0-9]+)', 1) AS INT) AS _batch_number
FROM STREAM read_files(
  '${landing_path}/customer/',
  format => 'csv',
  header => true,
  schema => 'c_customer_sk STRING, c_customer_id STRING, c_first_name STRING, c_last_name STRING, c_preferred_cust_flag STRING',
  rescuedDataColumn => '_rescued_data'
);
