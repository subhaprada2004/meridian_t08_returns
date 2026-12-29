-- Q2 - Customers above a return-frequency threshold, without revealing who they are
-- Parameters: min_trips INT 3 | state STRING All | max_rows INT 50
SELECT
  customer_token,
  max(sr_customer_sk) AS customer_key_as_you_may_see_it,
  max(customer_name) AS customer_name_as_you_may_see_it,
  max(return_trips_all_states) AS return_trips,
  sum(return_value) AS return_value,
  sum(net_loss) AS net_loss,
  max(last_return_date) AS last_return_date
FROM meridian_t08.gold.fct_returner_risk
WHERE (:state = 'All' OR store_state = :state)
GROUP BY customer_token
HAVING max(return_trips_all_states) > :min_trips
ORDER BY return_trips DESC, return_value DESC
LIMIT :max_rows;
