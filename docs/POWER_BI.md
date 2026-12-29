# Power BI report

A .pbix file can only be made in Power BI Desktop, so this part is done by hand.

## 1. Connect

1. In Databricks open SQL Warehouses > Serverless Starter Warehouse > Connection details. Copy Server hostname and HTTP path.
2. In Power BI Desktop: Get data > Azure Databricks or Databricks. Paste both values. Data connectivity mode: Import.
3. Sign in with your organisational or Databricks account (OAuth). If your workspace offers only a personal access token, create one with a short lifetime and revoke it in step 6. Never write the token into a file.
4. Choose `meridian_t08` > `gold` and load: `fct_returns`, `fct_refund_mix_monthly`, `dim_date`, `dim_store`, `dim_item`, `dim_reason`.

Why Import: the workspace has one 2X-Small warehouse shared with the dashboards, Genie and the job, and a daily quota. DirectQuery would send a query for every click. The data changes once a day, so a copy is fresh enough.

What Import means for security: the row filter and masks apply to the person who refreshes, and the result is stored in the file. Everybody who opens the file sees that person's rows. So refresh for sharing with an account that has only the rights of the readers. For per-viewer security use DirectQuery with single sign-on.

## 2. Relationships

Create a table for the state slicer: Modeling > New table

    DimState = DISTINCT(fct_refund_mix_monthly[store_state])

Then connect, all one-to-many with a single filter direction:

- dim_date[date_key] to fct_returns[return_date]
- dim_date[date_key] to fct_refund_mix_monthly[return_month]
- DimState[store_state] to dim_store[store_state]
- DimState[store_state] to fct_refund_mix_monthly[store_state]
- dim_store[store_key] to fct_returns[store_key]
- dim_item[item_key] to fct_returns[item_key]
- dim_reason[reason_version_key] to fct_returns[reason_version_key]

Delete any other relationship Power BI made by itself. Mark dim_date as the date table, on date_key.

## 3. Measures

    Return Value = SUM(fct_returns[return_amount])

    Net Loss = SUM(fct_returns[net_loss])

    Net Loss Rate = DIVIDE([Net Loss], [Return Value])

    Return Count = COUNTROWS(fct_returns)

    Returns per Store =
    DIVIDE(
        CALCULATE(COUNTROWS(fct_returns), fct_returns[store_key] <> -1),
        CALCULATE(DISTINCTCOUNT(fct_returns[store_key]), fct_returns[store_key] <> -1)
    )

    High-Frequency Returners =
    CALCULATE(DISTINCTCOUNT(fct_returns[customer_token]), fct_returns[is_high_frequency_returner] = TRUE())

    Total Refunded =
    SUM(fct_refund_mix_monthly[cash_refund_total])
        + SUM(fct_refund_mix_monthly[charge_reversal_total])
        + SUM(fct_refund_mix_monthly[store_credit_total])

    Cash Refund Share = DIVIDE(SUM(fct_refund_mix_monthly[cash_refund_total]), [Total Refunded])

Set currency format on the money measures and percent on the two ratios.

## 4. Report page

- Cards: Return Value, Net Loss, Net Loss Rate, Returns per Store, High-Frequency Returners, Cash Refund Share.
- Line chart: dim_date[month_start] and Return Value. Use the column itself, not the date hierarchy.
- Bar chart: DimState[store_state] and Return Value.
- Bar chart: fct_returns[reason_description] and Return Count, Top N filter 10, without "No reason given".
- Slicers: dim_date[date_key] as Between, and DimState[store_state].
- Table: return_id, sr_customer_sk, return_amount, sr_refunded_cash. It shows the masks.

Screenshot of the page: `p9_report.png`.

The refund mix is monthly. When the date slicer starts or ends inside a month, Cash Refund Share counts a month only if its first day is selected.

## 5. Prove that it reconciles

Run this in Databricks and compare it with the cards, with no slicer set:

    SELECT MEASURE(return_value), MEASURE(net_loss), MEASURE(net_loss_rate),
           MEASURE(returns_per_store), MEASURE(high_frequency_returners)
    FROM meridian_t08.gold.mv_returns;
    SELECT MEASURE(cash_refund_share) FROM meridian_t08.gold.mv_refund_mix;

Screenshot both side by side: `p9_reconciliation.png`.

## 6. Restricted refresh and clean-up

1. Leave t08_admins, wait two minutes, then Refresh. Only TN and GA remain, keys are REDACTED and refund amounts are blank. Screenshot: `p9_restricted_refresh.png`.
2. Join t08_admins again and refresh.
3. File > Options and settings > Data source settings > Clear permissions, then save the report as `evidence/meridian_returns.pbix`.
4. If you made a token, revoke it: Settings > Developer > Personal access tokens.
