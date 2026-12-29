# Requirements checklist

Every point of the brief and of the Package 08 card. "Code" means the zip does it. "You" means MANUAL_STEPS.md, with the step number.

## Package 08 card

- Source tables store_returns, reason, store, item, customer, store_sales: code, src/notebooks/02_landing_simulator.py
- Fact sliced by return date: code, one calendar year per batch
- store_sales as a read-only lookup: code, only the matching sale lines land
- Row filter on store state: code, src/pipeline/gold.sql and 01_governance_setup.py
- Masks on sr_customer_sk, customer name and sr_refunded_cash: code
- Reasons revised in two batches, reported as valid at return time: code, batches 2 and 3, silver.returns_conformed
- KPI return value, net loss, returns per store, high-frequency returner count: code, mv_returns
- KPI refund mix: code, mv_refund_mix
- KPI top reasons: code, return_count by reason_description in mv_returns
- Visual data prep, top five reasons by item category: you, step 7
- Challenge 1, orphan returns flagged and quantified: code, is_orphan_return, saved query 3, dashboard tile, gate limit
- Challenge 2, returner risk with a parameterised threshold and no identity: code, fct_returner_risk, variable returner_threshold, saved query 2
- Challenge 3, two-tier masking: code, t08_analysts partial, t08_pii_readers full
- Baseline, one fact plus a second source with conformed dimensions: code
- Baseline, SCD Type 2 with point-in-time joins: code
- Baseline, changes over several batches: code, reasons 1 and 2 have three versions
- Baseline, multi-value row security: code, several states per person or group

## Phase 0

- Setup, groups, tour: you, steps 1 to 4
- Data profile and system table list: you, step 5, with sql/03_profile_source.sql
- Design note: code, README
- Git repository and CLI: you, steps 1 and 5

## Phase 1

- Simulator with parameters, folders per entity and batch, bad data in every batch: code
- Streaming table per entity with three lineage columns, nothing filtered: code, bronze.sql
- Three batches, history and time travel: you, steps 6 and 8

## Phase 2

- Silver contract: code, README
- Renamed and typed columns, nine expectations with keep, drop and fail: code, silver.sql
- Quarantine that reconciles, one row per key: code, checked by the gate
- SCD Type 2 with AUTO CDC: code
- Visual data prep with more than four operator types and one parameter, exported to the repository and run by the job: you, step 7

## Phase 3

- Star schema with grains and comments on every table and column: code, gold.sql
- Metric view with six measures, two of them ratios, all described: code
- Metric view equals the fact table: code, gate, and you, step 8

## Phase 4

- Three governed tags with fixed values: you, step 4
- Tags on schemas and sensitive columns, and the audit: code, 04_apply_tags.py and the gate
- Security model: code, README
- Entitlements in a table: code, gov.store_state_entitlements
- Controls attached inside the pipeline: code
- Not silently filtered: code, gate, and you, step 9 with sql/06_filter_trap.sql
- Tests by changing groups: you, step 9
- Consumers have Gold only: code, grants
- Stretch, tag-driven policy: you, step 9 with sql/07_abac_stretch.sql

## Phase 5

- Bundle with variables catalog, warehouse_id and trainee, and targets dev (paused) and prod: code
- Schemas, volume, pipeline, jobs and dashboards as resources: code
- Job order, parameters, automatic next batch, gate, schedule, failure email: code
- Failure and repair of only the failed task: you, step 6

## Phase 6

- Three queries with text, date and number parameters, one on the metric view: code, sql/queries, saved by you in step 10
- Dashboard with parameters, filter, five counters, trend, state breakdown, detail table and definitions: code
- Assistant chart, publishing, schedule, restricted view: you, step 10

## Phase 7

- Did the last run succeed? Last run result, Job runs, Job results
- Which task is slowest? Average seconds per task, Slowest tasks
- How long do pipeline updates take? Pipeline update duration, Pipeline updates
- What consumes compute? DBUs by day, DBUs by product
- Which queries are slow? Slowest queries
- Is data quality getting worse? Quality checks that did not pass, Pipeline expectations per update
- Where does Gold data come from? Where Gold data comes from
- Two pages, ops quality results, visible failure: code, screenshots by you, steps 6 and 11
- Alternative when a system table is not readable: code, 06_collect_run_history.py
- Stretch, alert: code, after_first_run/alert.yml, step 6

## Phase 8

- Agent on two metric views and three Gold tables, instructions, four example queries, six benchmarks: code
- Benchmark run and six tests: you, step 12

## Phase 9

- Connection, model, measures, report, reconciliation, restricted refresh, token clean-up: you, step 13 with docs/POWER_BI.md

## Phase 10

- Scheduled run, README completed, demonstration: you, step 14 with docs/DEMO_SCRIPT.md
