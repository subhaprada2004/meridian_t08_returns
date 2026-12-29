-- Run the SAME statements after each change of group membership and screenshot each time.
-- Wait about two minutes after a change, and use a new query tab if the result looks old.
USE CATALOG meridian_t08;

-- A. Who am I?
SELECT current_user() AS me,
       is_account_group_member('t08_admins') AS is_admin,
       is_account_group_member('t08_analysts') AS is_analyst,
       is_account_group_member('t08_pii_readers') AS is_pii_reader;

-- B. Row filter: which states can I see?
SELECT store_state, count(*) AS returns, sum(return_amount) AS return_value
FROM gold.fct_returns GROUP BY 1 ORDER BY 1;

-- C. Column masks: what do I see of the customer?
SELECT customer_token, sr_customer_sk, customer_name, store_state, return_trips_all_states, return_value, is_high_frequency_returner
FROM gold.fct_returner_risk
WHERE is_high_frequency_returner ORDER BY return_trips_all_states DESC, customer_token LIMIT 10;
SELECT return_id, sr_customer_sk, return_amount, sr_refunded_cash, sr_reversed_charge, sr_store_credit
FROM gold.fct_returns ORDER BY return_id LIMIT 10;

-- D. Change the states of a non-admin user (multi-value: one row per state)
INSERT INTO gov.store_state_entitlements VALUES ('USER', current_user(), 'TX');
DELETE FROM gov.store_state_entitlements WHERE principal = current_user() AND state_code = 'TX';
