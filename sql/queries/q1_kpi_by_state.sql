-- Q1 - KPIs by state for a period (reads the metric view)
-- Parameters: from_date DATE 1998-01-01 | to_date DATE 2000-12-31 | category STRING All
SELECT
  store_state,
  MEASURE(return_value) AS return_value,
  MEASURE(net_loss) AS net_loss,
  MEASURE(net_loss_rate) AS net_loss_rate,
  MEASURE(returns_per_store) AS returns_per_store,
  MEASURE(high_frequency_returners) AS high_frequency_returners
FROM meridian_t08.gold.mv_returns
WHERE return_date BETWEEN :from_date AND :to_date
  AND (:category = 'All' OR item_category = :category)
GROUP BY store_state
ORDER BY return_value DESC;
