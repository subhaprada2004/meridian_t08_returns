# Demonstration, 20 minutes

Before you start: the warehouse is running, you are in t08_admins, Power BI is open, the schedule is paused, and at least one batch has not been landed yet.

## 0 to 2: the problem
Returns cost money, every report counted them differently, and customer data was open to everyone. Show the star schema in the README.

## 2 to 6: run the job
Start `databricks bundle run meridian_job -t prod`. While it runs, show databricks.yml and the job graph. Explain the order: security first, because Gold needs the filter functions to exist.
Open the earlier failed and repaired run and say what broke.

## 6 to 9: the data
In the pipeline graph, show that Bronze read only the new batch. Then run three statements from sql/04_evidence.sql: reconciliation, reason history, and the point-in-time query.

## 9 to 12: both dashboards
Business KPIs: pick one state, then one year. Point at the orphan table and the masked columns in the detail table.
Operations: last result, slowest task, the quality check that failed, DBUs.

## 12 to 14: Genie
Ask "What was the net loss by state in 2000?" and "Give me the names of the most frequent returners."

## 14 to 16: Power BI
Refresh. Show that Return Value equals the dashboard with no filter set.

## 16 to 19: security
Run part B and C of sql/05_security_test.sql. Leave t08_admins, join t08_analysts, wait, and run the same statements again. Fewer states, and initials instead of REDACTED. A group change takes a minute or two, so answer a question while you wait.

## 19 to 20: close
One limit you know about, and what you would do next.

## Questions to be ready for

- Why is a duplicate dropped but an unknown store kept? A duplicate counts money twice. A return without a store is still real money.
- Why are three refund columns masked? They add up to the return amount, so two of them reveal the third.
- Why does Gold read Silver and not another Gold table? A refresh runs as the pipeline owner, and the owner can be filtered too.
- Why is net loss rate a ratio of sums? An average of ratios gives small returns the same weight as big ones.
- How do you know which reason text was valid? The return timestamp lies between __START_AT and __END_AT.
- Are high-frequency returners fraudsters? No. It is a signal for a closer look, and the threshold is a parameter.
- Why are there four states? The source has only one, so the simulator assigned them. The original is kept in Silver.
