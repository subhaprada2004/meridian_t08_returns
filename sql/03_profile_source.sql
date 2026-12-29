-- Phase 0 data profile. Run each statement and copy the results into the README.
DESCRIBE TABLE samples.tpcds_sf1.store_returns;
DESCRIBE TABLE samples.tpcds_sf1.reason;
DESCRIBE TABLE samples.tpcds_sf1.store;
DESCRIBE TABLE samples.tpcds_sf1.item;
DESCRIBE TABLE samples.tpcds_sf1.customer;
DESCRIBE TABLE samples.tpcds_sf1.store_sales;

-- Rows, uniqueness of the business key, date range
SELECT count(*) AS returns,
       count(DISTINCT sr_ticket_number, sr_item_sk) AS distinct_keys,
       date_add(DATE'1900-01-01', CAST(min(sr_returned_date_sk) - 2415021 AS INT)) AS first_return,
       date_add(DATE'1900-01-01', CAST(max(sr_returned_date_sk) - 2415021 AS INT)) AS last_return
FROM samples.tpcds_sf1.store_returns;

-- Null rates, percent
SELECT round(100 * avg(CASE WHEN sr_returned_date_sk IS NULL THEN 1 ELSE 0 END), 2) AS return_date,
       round(100 * avg(CASE WHEN sr_customer_sk IS NULL THEN 1 ELSE 0 END), 2) AS customer,
       round(100 * avg(CASE WHEN sr_store_sk IS NULL THEN 1 ELSE 0 END), 2) AS store,
       round(100 * avg(CASE WHEN sr_reason_sk IS NULL THEN 1 ELSE 0 END), 2) AS reason,
       round(100 * avg(CASE WHEN sr_return_amt IS NULL THEN 1 ELSE 0 END), 2) AS return_amount
FROM samples.tpcds_sf1.store_returns;

-- How many states do the stores cover? One state means demonstration states are assigned.
SELECT s_state, count(*) AS stores FROM samples.tpcds_sf1.store GROUP BY s_state;

-- Orphan returns in the source (expected: 0, so the simulator adds some)
SELECT count(*) AS orphan_returns
FROM samples.tpcds_sf1.store_returns r
LEFT ANTI JOIN samples.tpcds_sf1.store_sales s
  ON r.sr_ticket_number = s.ss_ticket_number AND r.sr_item_sk = s.ss_item_sk;

-- Step 6 of Phase 0: which system tables are visible to you? Copy the list into the README.
SELECT table_schema, table_name
FROM system.information_schema.tables
WHERE table_catalog = 'system'
  AND table_schema IN ('billing', 'lakeflow', 'query', 'access')
ORDER BY 1, 2;
