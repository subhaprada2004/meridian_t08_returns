-- SILVER: typed, validated, deduplicated, historised.

-- 1. Type every column and test every rule ONCE. Silver keeps the rows where
--    _dq_failed_rules is empty; quarantine keeps all the others. Because both read
--    the same list, Bronze rows = Silver rows + quarantine rows always holds.
CREATE TEMPORARY VIEW returns_typed AS
SELECT
  try_cast(sr_ticket_number AS BIGINT) AS ticket_number,
  try_cast(sr_item_sk AS BIGINT) AS item_key,
  try_cast(sr_customer_sk AS BIGINT) AS customer_key,
  try_cast(sr_store_sk AS BIGINT) AS store_key,
  try_cast(sr_reason_sk AS BIGINT) AS reason_key,
  -- TPC-DS date keys are Julian day numbers: 2415021 is 1900-01-01
  date_add(DATE'1900-01-01', try_cast(sr_returned_date_sk AS INT) - 2415021) AS return_date,
  -- time keys are seconds after midnight
  timestampadd(SECOND, coalesce(try_cast(sr_return_time_sk AS INT), 0),
    CAST(date_add(DATE'1900-01-01', try_cast(sr_returned_date_sk AS INT) - 2415021) AS TIMESTAMP)) AS returned_at,
  try_cast(sr_return_quantity AS INT) AS return_quantity,
  try_cast(sr_return_amt AS DECIMAL(9,2)) AS return_amount,
  try_cast(sr_return_tax AS DECIMAL(9,2)) AS return_tax,
  try_cast(sr_fee AS DECIMAL(9,2)) AS return_fee,
  try_cast(sr_return_ship_cost AS DECIMAL(9,2)) AS return_ship_cost,
  try_cast(sr_refunded_cash AS DECIMAL(9,2)) AS refunded_cash,
  try_cast(sr_reversed_charge AS DECIMAL(9,2)) AS reversed_charge,
  try_cast(sr_store_credit AS DECIMAL(9,2)) AS store_credit,
  try_cast(sr_net_loss AS DECIMAL(9,2)) AS net_loss,
  filter(array(
    CASE WHEN try_cast(sr_ticket_number AS BIGINT) IS NULL OR try_cast(sr_item_sk AS BIGINT) IS NULL
         THEN 'missing_business_key' END,
    CASE WHEN try_cast(sr_returned_date_sk AS INT) IS NULL
         THEN 'missing_return_date' END,
    CASE WHEN sr_return_quantity IS NOT NULL AND coalesce(try_cast(sr_return_quantity AS INT), 0) <= 0
         THEN 'invalid_quantity' END,
    CASE WHEN sr_return_amt IS NOT NULL AND coalesce(try_cast(sr_return_amt AS DECIMAL(9,2)), -1) < 0
         THEN 'invalid_amount' END
  ), r -> r IS NOT NULL) AS _broken_rules,
  sr_ticket_number AS _raw_ticket_number,
  sr_item_sk AS _raw_item_sk,
  sr_return_quantity AS _raw_return_quantity,
  sr_return_amt AS _raw_return_amt,
  _source_file, _ingested_at, _batch_number
FROM ${bronze}.store_returns;

CREATE TEMPORARY VIEW returns_checked AS
SELECT
  * EXCEPT (_broken_rules, _occurrence),
  -- only rows that pass every other rule compete to be the first copy, so a broken
  -- copy can never push out a good one
  CASE WHEN size(_broken_rules) > 0 THEN _broken_rules
       WHEN _occurrence > 1 THEN array('duplicate_business_key')
       ELSE _broken_rules END AS _dq_failed_rules
FROM (
  SELECT *,
    row_number() OVER (
      PARTITION BY ticket_number, item_key, size(_broken_rules) > 0
      ORDER BY _batch_number, _ingested_at, _source_file, returned_at, return_amount, net_loss
    ) AS _occurrence
  FROM returns_typed
);

-- 2. Silver returns: one row per ticket number and item.
CREATE OR REFRESH MATERIALIZED VIEW ${silver}.returns (
  -- fail: a row that cannot be traced to a file means ingestion itself is broken
  CONSTRAINT lineage_present EXPECT (_source_file IS NOT NULL AND _batch_number IS NOT NULL) ON VIOLATION FAIL UPDATE,
  -- drop: these rows cannot be identified, dated or valued, so they go to quarantine
  CONSTRAINT valid_business_key EXPECT (NOT array_contains(_dq_failed_rules, 'missing_business_key')) ON VIOLATION DROP ROW,
  CONSTRAINT valid_return_date EXPECT (NOT array_contains(_dq_failed_rules, 'missing_return_date')) ON VIOLATION DROP ROW,
  CONSTRAINT valid_quantity EXPECT (NOT array_contains(_dq_failed_rules, 'invalid_quantity')) ON VIOLATION DROP ROW,
  CONSTRAINT valid_amount EXPECT (NOT array_contains(_dq_failed_rules, 'invalid_amount')) ON VIOLATION DROP ROW,
  CONSTRAINT unique_business_key EXPECT (NOT array_contains(_dq_failed_rules, 'duplicate_business_key')) ON VIOLATION DROP ROW,
  -- keep and record: the money is real even when a reference is missing
  CONSTRAINT known_customer EXPECT (customer_key IS NOT NULL),
  CONSTRAINT known_store EXPECT (store_key IS NOT NULL),
  CONSTRAINT known_reason EXPECT (reason_key IS NOT NULL)
)
COMMENT 'Validated store returns. Grain: one row per ticket number and item.'
AS SELECT * EXCEPT (_raw_ticket_number, _raw_item_sk, _raw_return_quantity, _raw_return_amt)
FROM returns_checked;

-- 3. Quarantine: every rejected row with its reasons and its original text values.
CREATE OR REFRESH MATERIALIZED VIEW ${ops}.quarantine_returns
COMMENT 'Return lines rejected by Silver, with the rules they broke. Grain: one row per rejected Bronze row.'
AS SELECT
  _dq_failed_rules AS failed_rules,
  _raw_ticket_number AS raw_ticket_number,
  _raw_item_sk AS raw_item_sk,
  _raw_return_quantity AS raw_return_quantity,
  _raw_return_amt AS raw_return_amt,
  return_date,
  _source_file, _ingested_at, _batch_number
FROM returns_checked
WHERE size(_dq_failed_rules) > 0;

-- 4. Reason as SCD Type 2. The sequence column is the business effective date, so
--    __START_AT and __END_AT are real validity dates usable for point-in-time joins.
CREATE OR REFRESH STREAMING TABLE ${silver}.reason_changes (
  CONSTRAINT valid_reason_key EXPECT (reason_key IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT valid_effective_date EXPECT (effective_from IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'Typed change feed for return reasons. Grain: one row per reason and effective date.'
AS SELECT
  try_cast(r_reason_sk AS BIGINT) AS reason_key,
  trim(r_reason_id) AS reason_id,
  trim(r_reason_desc) AS reason_description,
  try_cast(effective_from AS TIMESTAMP) AS effective_from
FROM STREAM(${bronze}.reason);

CREATE OR REFRESH STREAMING TABLE ${silver}.reason_history
COMMENT 'Return reasons, SCD Type 2. Grain: one row per reason and validity period.';

CREATE FLOW reason_scd2 AS AUTO CDC INTO ${silver}.reason_history
FROM STREAM(${silver}.reason_changes)
KEYS (reason_key)
SEQUENCE BY effective_from
COLUMNS * EXCEPT (effective_from)
STORED AS SCD TYPE 2;

-- 5. Other dimensions: current state, one row per key.
CREATE OR REFRESH MATERIALIZED VIEW ${silver}.store (
  CONSTRAINT valid_store_key EXPECT (store_key IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT valid_state EXPECT (store_state RLIKE '^[A-Z]{2}$')
)
COMMENT 'Stores. Grain: one row per store key. store_state is the row-filter dimension.'
AS SELECT
  CAST(s_store_sk AS BIGINT) AS store_key,
  trim(s_store_id) AS store_id,
  trim(s_store_name) AS store_name,
  trim(s_city) AS store_city,
  upper(trim(s_assigned_state)) AS store_state,
  upper(trim(s_state)) AS source_state
FROM ${bronze}.store
QUALIFY row_number() OVER (PARTITION BY s_store_sk ORDER BY _batch_number DESC, _ingested_at DESC) = 1;

CREATE OR REFRESH MATERIALIZED VIEW ${silver}.item (
  CONSTRAINT valid_item_key EXPECT (item_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'Items. Grain: one row per item key.'
AS SELECT
  CAST(i_item_sk AS BIGINT) AS item_key,
  trim(i_item_id) AS item_id,
  trim(i_product_name) AS product_name,
  trim(i_brand) AS brand,
  trim(i_class) AS item_class,
  coalesce(nullif(trim(i_category), ''), 'Uncategorised') AS item_category
FROM ${bronze}.item
QUALIFY row_number() OVER (PARTITION BY i_item_sk ORDER BY _batch_number DESC, _ingested_at DESC) = 1;

CREATE OR REFRESH MATERIALIZED VIEW ${silver}.customer (
  CONSTRAINT valid_customer_key EXPECT (customer_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'Customers in the project cohort. Grain: one row per customer key. Personal data: no consumer access.'
AS SELECT
  CAST(c_customer_sk AS BIGINT) AS customer_key,
  trim(c_customer_id) AS customer_id,
  nullif(trim(c_first_name), '') AS first_name,
  nullif(trim(c_last_name), '') AS last_name,
  upper(trim(c_preferred_cust_flag)) = 'Y' AS is_preferred_customer
FROM ${bronze}.customer
QUALIFY row_number() OVER (PARTITION BY c_customer_sk ORDER BY _batch_number DESC, _ingested_at DESC) = 1;

CREATE OR REFRESH MATERIALIZED VIEW ${silver}.sales_lookup (
  CONSTRAINT valid_sale_key EXPECT (ticket_number IS NOT NULL AND item_key IS NOT NULL) ON VIOLATION DROP ROW
)
COMMENT 'Sale lines behind the returns. Grain: one row per ticket number and item. Lookup only.'
AS SELECT
  try_cast(ss_ticket_number AS BIGINT) AS ticket_number,
  try_cast(ss_item_sk AS BIGINT) AS item_key,
  date_add(DATE'1900-01-01', try_cast(ss_sold_date_sk AS INT) - 2415021) AS sale_date,
  try_cast(ss_quantity AS INT) AS sold_quantity,
  try_cast(ss_net_paid AS DECIMAL(9,2)) AS sale_net_paid
FROM ${bronze}.store_sales_lookup
QUALIFY row_number() OVER (PARTITION BY ss_ticket_number, ss_item_sk ORDER BY _batch_number, _ingested_at) = 1;

-- 6. Conformed returns: point-in-time reason and orphan check. Gold and the visual
--    data prep both read this table, so both use the same reason text.
CREATE OR REFRESH MATERIALIZED VIEW ${silver}.returns_conformed (
  CONSTRAINT has_matching_sale EXPECT (NOT is_orphan_return),
  CONSTRAINT reason_resolved EXPECT (reason_key IS NULL OR reason_description IS NOT NULL)
)
COMMENT 'Validated returns with the reason text valid at return time and an orphan flag. Grain: one row per ticket number and item.'
AS SELECT
  r.ticket_number, r.item_key, r.customer_key, r.store_key, r.reason_key,
  r.return_date, r.returned_at,
  r.return_quantity, r.return_amount, r.return_tax, r.return_fee, r.return_ship_cost,
  r.refunded_cash, r.reversed_charge, r.store_credit, r.net_loss,
  h.reason_description,
  h.__START_AT AS reason_valid_from,
  s.ticket_number IS NULL AS is_orphan_return,
  s.sale_date,
  s.sale_net_paid,
  r._batch_number
FROM ${silver}.returns r
LEFT JOIN ${silver}.reason_history h
  ON r.reason_key = h.reason_key
 AND r.returned_at >= h.__START_AT
 AND (r.returned_at < h.__END_AT OR h.__END_AT IS NULL)
LEFT JOIN ${silver}.sales_lookup s
  ON r.ticket_number = s.ticket_number
 AND r.item_key = s.item_key;
