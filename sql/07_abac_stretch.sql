-- Phase 4, step 10 (stretch goal): a mask driven by a tag instead of by a column name.
-- It runs on a small ordinary Delta table, not on the pipeline tables, for two reasons:
--   a column may not have an explicit mask and a policy mask for the same reader, and
--   a pipeline refresh fails if the pipeline owner is subject to a policy on its tables.
-- If CREATE POLICY is not available in your workspace, write that in the README and stop here.
USE CATALOG meridian_t08;

CREATE OR REPLACE TABLE gov.abac_demo AS
SELECT customer_key, concat_ws(' ', first_name, last_name) AS customer_name
FROM silver.customer WHERE first_name IS NOT NULL ORDER BY customer_key LIMIT 20;

SET TAG ON COLUMN meridian_t08.gov.abac_demo.customer_name `returns_pii_type` = `name`;

CREATE OR REPLACE FUNCTION gov.redact_text(p_value STRING) RETURNS STRING RETURN 'REDACTED';

CREATE POLICY mask_names_by_tag
ON TABLE meridian_t08.gov.abac_demo
COMMENT 'Redact every column tagged as a name, except for PII readers'
COLUMN MASK meridian_t08.gov.redact_text
TO `account users` EXCEPT `t08_pii_readers`
FOR TABLES
MATCH COLUMNS has_tag_value('returns_pii_type', 'name') AS name_column
ON COLUMN name_column;

-- REDACTED unless you are in t08_pii_readers. No column name appears in the policy.
SELECT * FROM gov.abac_demo;

-- Clean up
DROP POLICY mask_names_by_tag ON TABLE meridian_t08.gov.abac_demo;
DROP TABLE gov.abac_demo;
DROP FUNCTION gov.redact_text;
