-- Q3 - Orphan returns above a value, by month and state
-- Parameters: from_date DATE 1998-01-01 | min_value DECIMAL 0 | state STRING All
SELECT
  return_month,
  store_state,
  count(*) AS orphan_returns,
  sum(return_amount) AS orphan_value,
  sum(net_loss) AS orphan_net_loss
FROM meridian_t08.gold.fct_returns
WHERE is_orphan_return
  AND return_date >= :from_date
  AND return_amount >= :min_value
  AND (:state = 'All' OR store_state = :state)
GROUP BY return_month, store_state
ORDER BY return_month, store_state;
