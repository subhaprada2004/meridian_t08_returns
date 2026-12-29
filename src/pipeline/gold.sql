-- GOLD: star schema. Row filters and column masks are declared here, inside the
-- table definitions, because these tables belong to the pipeline: settings added
-- later with ALTER can be reverted by the next update.
-- Every table reads Silver, never another filtered Gold table. A refresh runs as the
-- pipeline owner, so reading a filtered table would silently drop the owner's hidden rows.

-- A customer token is a salted hash. It lets anyone count and follow a returner
-- without learning who the person is. The salt lives in the gov schema.
CREATE TEMPORARY VIEW customer_tokens AS
SELECT
  c.customer_key,
  concat('C', substr(sha2(concat(p.salt, '|', CAST(c.customer_key AS STRING)), 256), 1, 15)) AS customer_token
FROM ${silver}.customer c
CROSS JOIN ${gov}.pseudonym_salt p;

-- Return frequency per customer over ALL states. A trip is one ticket, so five items
-- on one receipt count as one trip.
CREATE TEMPORARY VIEW customer_frequency AS
SELECT
  customer_key,
  count(DISTINCT ticket_number) AS return_trips,
  count(DISTINCT ticket_number) > CAST('${returner_threshold}' AS INT) AS is_high_frequency_returner
FROM ${silver}.returns_conformed
WHERE customer_key IS NOT NULL
GROUP BY customer_key;

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.dim_date (
  date_key DATE COMMENT 'Calendar date. Key.',
  calendar_year INT COMMENT 'Calendar year',
  calendar_quarter STRING COMMENT 'Year and quarter, for example 1999-Q2',
  month_start DATE COMMENT 'First day of the month',
  month_name STRING COMMENT 'Year and month, for example 1999-04',
  day_name STRING COMMENT 'Day of the week'
)
COMMENT 'Calendar. Grain: one row per day.'
AS SELECT
  d AS date_key,
  year(d) AS calendar_year,
  concat(year(d), '-Q', quarter(d)) AS calendar_quarter,
  CAST(trunc(d, 'MM') AS DATE) AS month_start,
  date_format(d, 'yyyy-MM') AS month_name,
  date_format(d, 'EEEE') AS day_name
FROM (
  SELECT explode(sequence(first_day, last_day, INTERVAL 1 DAY)) AS d
  FROM (
    SELECT CAST(trunc(min(return_date), 'YEAR') AS DATE) AS first_day,
           last_day(max(return_date)) AS last_day
    FROM ${silver}.returns_conformed
  )
);

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.dim_store (
  store_key BIGINT COMMENT 'Store key. -1 means the return did not name a store.',
  store_id STRING COMMENT 'Business identifier of the store',
  store_label STRING COMMENT 'Store name and key, for reports',
  store_city STRING COMMENT 'City',
  store_state STRING COMMENT 'Two-letter state. Row-filter dimension. ?? means unknown.'
)
COMMENT 'Stores, filtered by state entitlement. Grain: one row per store.'
WITH ROW FILTER ${catalog}.${gov}.store_state_filter ON (store_state)
AS SELECT
  store_key, store_id,
  concat(coalesce(store_name, 'store'), ' #', CAST(store_key AS STRING)) AS store_label,
  store_city, store_state
FROM ${silver}.store
UNION ALL
SELECT CAST(-1 AS BIGINT), 'UNKNOWN', 'Unknown store', CAST(NULL AS STRING), '??';

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.dim_item (
  item_key BIGINT COMMENT 'Item key',
  item_id STRING COMMENT 'Business identifier of the item',
  product_name STRING COMMENT 'Product name',
  brand STRING COMMENT 'Brand',
  item_class STRING COMMENT 'Class inside the category',
  item_category STRING COMMENT 'Category, for example Shoes'
)
COMMENT 'Items. Grain: one row per item.'
AS SELECT item_key, item_id, product_name, brand, item_class, item_category
FROM ${silver}.item;

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.dim_reason (
  reason_version_key STRING COMMENT 'Reason key and version start date. Key, joined from fct_returns.',
  reason_key BIGINT COMMENT 'Reason key. -1 means no reason was given.',
  version_number INT COMMENT 'Version of the wording, starting at 1',
  reason_description STRING COMMENT 'Wording valid during this version',
  valid_from TIMESTAMP COMMENT 'Start of validity, inclusive',
  valid_to TIMESTAMP COMMENT 'End of validity, exclusive. Empty means current.',
  is_current BOOLEAN COMMENT 'True for the version in force now'
)
COMMENT 'Return reasons with full history (SCD Type 2). Grain: one row per reason version.'
AS SELECT
  concat(CAST(reason_key AS STRING), '-', date_format(__START_AT, 'yyyyMMdd')) AS reason_version_key,
  reason_key,
  CAST(row_number() OVER (PARTITION BY reason_key ORDER BY __START_AT) AS INT) AS version_number,
  reason_description,
  __START_AT AS valid_from,
  __END_AT AS valid_to,
  __END_AT IS NULL AS is_current
FROM ${silver}.reason_history
UNION ALL
SELECT '-1', CAST(-1 AS BIGINT), 1, 'No reason given', TIMESTAMP'1900-01-01 00:00:00', CAST(NULL AS TIMESTAMP), true;

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.dim_customer (
  customer_token STRING COMMENT 'Pseudonym of the customer, safe for every reader. Key. UNKNOWN means no customer was recorded.',
  customer_key STRING MASK ${catalog}.${gov}.mask_customer_key COMMENT 'Source customer key (c_customer_sk). Masked.',
  customer_name STRING MASK ${catalog}.${gov}.mask_customer_name COMMENT 'Customer name. Masked.',
  is_preferred_customer BOOLEAN COMMENT 'Loyalty flag'
)
COMMENT 'Customers with masked identity. Grain: one row per customer.'
AS SELECT
  t.customer_token,
  CAST(c.customer_key AS STRING) AS customer_key,
  nullif(trim(concat_ws(' ', c.first_name, c.last_name)), '') AS customer_name,
  coalesce(c.is_preferred_customer, false) AS is_preferred_customer
FROM ${silver}.customer c
JOIN customer_tokens t ON c.customer_key = t.customer_key
UNION ALL
SELECT 'UNKNOWN', CAST(NULL AS STRING), CAST(NULL AS STRING), false;

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.fct_returns (
  return_id STRING COMMENT 'Ticket number and item key. Unique.',
  return_date DATE COMMENT 'Date of the return. Joins dim_date.',
  return_month DATE COMMENT 'First day of the return month',
  ticket_number BIGINT COMMENT 'Sales ticket the customer returned against',
  item_key BIGINT COMMENT 'Joins dim_item',
  store_key BIGINT COMMENT 'Joins dim_store. -1 means unknown.',
  store_state STRING COMMENT 'State of the store. Row-filter dimension. ?? means unknown.',
  reason_version_key STRING COMMENT 'Joins dim_reason: the version valid at return time',
  reason_description STRING COMMENT 'Reason wording valid at return time',
  customer_token STRING COMMENT 'Pseudonym. Joins dim_customer.',
  sr_customer_sk STRING MASK ${catalog}.${gov}.mask_customer_key COMMENT 'Source customer key. Masked.',
  return_quantity INT COMMENT 'Units returned',
  return_amount DECIMAL(9,2) COMMENT 'Value of the goods returned, before tax, USD',
  net_loss DECIMAL(9,2) COMMENT 'Loss to the business from this return, USD',
  sr_refunded_cash DECIMAL(9,2) MASK ${catalog}.${gov}.mask_refund_amount COMMENT 'Cash refunded, USD. Masked.',
  sr_reversed_charge DECIMAL(9,2) MASK ${catalog}.${gov}.mask_refund_amount COMMENT 'Card charge reversed, USD. Masked, because return amount minus the other tenders reveals the cash.',
  sr_store_credit DECIMAL(9,2) MASK ${catalog}.${gov}.mask_refund_amount COMMENT 'Store credit given, USD. Masked for the same reason.',
  is_orphan_return BOOLEAN COMMENT 'True when no sale line matches the ticket and item',
  sale_date DATE COMMENT 'Date of the original sale. Empty for orphans.',
  days_to_return INT COMMENT 'Days from sale to return',
  is_high_frequency_returner BOOLEAN COMMENT 'True when the customer has more return trips than the threshold, over all states',
  batch_number INT COMMENT 'Landing batch the row arrived in'
)
COMMENT 'Store returns, filtered by state entitlement. Grain: one row per returned item per ticket.'
WITH ROW FILTER ${catalog}.${gov}.store_state_filter ON (store_state)
AS SELECT
  concat(CAST(r.ticket_number AS STRING), '-', CAST(r.item_key AS STRING)) AS return_id,
  r.return_date,
  CAST(trunc(r.return_date, 'MM') AS DATE) AS return_month,
  r.ticket_number,
  r.item_key,
  coalesce(s.store_key, CAST(-1 AS BIGINT)) AS store_key,
  coalesce(s.store_state, '??') AS store_state,
  coalesce(concat(CAST(r.reason_key AS STRING), '-', date_format(r.reason_valid_from, 'yyyyMMdd')), '-1') AS reason_version_key,
  coalesce(r.reason_description, 'No reason given') AS reason_description,
  coalesce(t.customer_token, 'UNKNOWN') AS customer_token,
  CAST(r.customer_key AS STRING) AS sr_customer_sk,
  r.return_quantity,
  r.return_amount,
  r.net_loss,
  r.refunded_cash AS sr_refunded_cash,
  r.reversed_charge AS sr_reversed_charge,
  r.store_credit AS sr_store_credit,
  r.is_orphan_return,
  r.sale_date,
  datediff(r.return_date, r.sale_date) AS days_to_return,
  coalesce(f.is_high_frequency_returner, false) AS is_high_frequency_returner,
  r._batch_number AS batch_number
FROM ${silver}.returns_conformed r
LEFT JOIN ${silver}.store s ON r.store_key = s.store_key
LEFT JOIN customer_tokens t ON r.customer_key = t.customer_key
LEFT JOIN customer_frequency f ON r.customer_key = f.customer_key;

-- Refund mix is a KPI, but the row-level refund columns are masked. This table holds
-- the monthly totals per state, which reveal no single refund, so every reader can
-- see the mix without seeing anyone's cash refund.
CREATE OR REFRESH MATERIALIZED VIEW ${gold}.fct_refund_mix_monthly (
  return_month DATE COMMENT 'First day of the return month',
  store_state STRING COMMENT 'State of the store. Row-filter dimension.',
  return_lines BIGINT COMMENT 'Number of return lines behind the totals',
  cash_refund_total DECIMAL(18,2) COMMENT 'Cash refunded, USD',
  charge_reversal_total DECIMAL(18,2) COMMENT 'Card charges reversed, USD',
  store_credit_total DECIMAL(18,2) COMMENT 'Store credit given, USD'
)
COMMENT 'Refund totals by tender. Grain: one row per month and state.'
WITH ROW FILTER ${catalog}.${gov}.store_state_filter ON (store_state)
AS SELECT
  CAST(trunc(r.return_date, 'MM') AS DATE) AS return_month,
  coalesce(s.store_state, '??') AS store_state,
  count(*) AS return_lines,
  CAST(sum(coalesce(r.refunded_cash, 0)) AS DECIMAL(18,2)) AS cash_refund_total,
  CAST(sum(coalesce(r.reversed_charge, 0)) AS DECIMAL(18,2)) AS charge_reversal_total,
  CAST(sum(coalesce(r.store_credit, 0)) AS DECIMAL(18,2)) AS store_credit_total
FROM ${silver}.returns_conformed r
LEFT JOIN ${silver}.store s ON r.store_key = s.store_key
GROUP BY 1, 2;

CREATE OR REFRESH MATERIALIZED VIEW ${gold}.fct_returner_risk (
  customer_token STRING COMMENT 'Pseudonym. Joins dim_customer.',
  store_state STRING COMMENT 'State of the stores returned to. Row-filter dimension.',
  sr_customer_sk STRING MASK ${catalog}.${gov}.mask_customer_key COMMENT 'Source customer key. Masked.',
  customer_name STRING MASK ${catalog}.${gov}.mask_customer_name COMMENT 'Customer name. Masked.',
  return_trips_in_state BIGINT COMMENT 'Distinct tickets returned against in this state. Do not add up over states: one ticket can be returned in two states.',
  return_trips_all_states BIGINT COMMENT 'Distinct tickets returned against anywhere. The threshold is applied to this number.',
  return_lines BIGINT COMMENT 'Items returned in this state',
  return_value DECIMAL(18,2) COMMENT 'Value returned in this state, USD',
  net_loss DECIMAL(18,2) COMMENT 'Loss in this state, USD',
  orphan_lines BIGINT COMMENT 'Lines with no matching sale',
  last_return_date DATE COMMENT 'Latest return in this state',
  is_high_frequency_returner BOOLEAN COMMENT 'True when return trips over all states are above the threshold'
)
COMMENT 'Returner risk without exposed identity. Grain: one row per customer and state.'
WITH ROW FILTER ${catalog}.${gov}.store_state_filter ON (store_state)
AS SELECT
  t.customer_token,
  coalesce(s.store_state, '??') AS store_state,
  CAST(c.customer_key AS STRING) AS sr_customer_sk,
  nullif(trim(concat_ws(' ', c.first_name, c.last_name)), '') AS customer_name,
  count(DISTINCT r.ticket_number) AS return_trips_in_state,
  f.return_trips AS return_trips_all_states,
  count(*) AS return_lines,
  CAST(sum(coalesce(r.return_amount, 0)) AS DECIMAL(18,2)) AS return_value,
  CAST(sum(coalesce(r.net_loss, 0)) AS DECIMAL(18,2)) AS net_loss,
  count_if(r.is_orphan_return) AS orphan_lines,
  max(r.return_date) AS last_return_date,
  f.is_high_frequency_returner
FROM ${silver}.returns_conformed r
JOIN ${silver}.customer c ON r.customer_key = c.customer_key
JOIN customer_tokens t ON r.customer_key = t.customer_key
JOIN customer_frequency f ON r.customer_key = f.customer_key
LEFT JOIN ${silver}.store s ON r.store_key = s.store_key
GROUP BY ALL;
