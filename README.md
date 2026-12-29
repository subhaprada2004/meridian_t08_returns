# Project Meridian, Package 08: Meridian Returns

A governed lakehouse for returns abuse and loss, on Databricks Free Edition. Trainee 08.

Start with MANUAL_STEPS.md. It lists everything that has to be done by hand, in order.

## What is in the repository

- databricks.yml: the bundle, with its variables and the dev and prod targets
- resources: schemas, volume, pipeline, jobs and dashboards
- after_first_run: the alert and the Genie Agent, switched on after the first run
- src/pipeline: bronze.sql, silver.sql and gold.sql
- src/notebooks: the job tasks, in running order
- src/metric_views: the only place where KPIs are defined
- src/vdp: the visual data prep file
- src/dashboards: the business KPI and operations dashboards
- sql: setup, governed tags, source profile, evidence, security tests and the three saved queries
- docs/POWER_BI.md: the Power BI report
- docs/REQUIREMENTS_CHECKLIST.md: every requirement of the brief and where it is met
- docs/DEMO_SCRIPT.md: the 20-minute demonstration

## Flow

Volume (CSV batches) > Bronze (append-only) > Silver (validated, historised) and quarantine > Gold (star schema with row filters and masks) > metric views > dashboards, Genie, SQL and Power BI.

Job order: governance_setup > land_files > medallion_pipeline > metric_views, apply_tags and visual_data_prep side by side > quality_gate. At most three tasks run together, inside the limit of five.

## Data profile

These figures come from TPC-DS data at scale factor 1, made with DuckDB's TPC-DS generator, not from the Databricks samples catalog. Confirm them with sql/03_profile_source.sql and correct any that differ.

- store_returns: 287,514 rows, unique on sr_ticket_number and sr_item_sk
- Return dates: 1998-01-06 to 2003-07-01
- Empty values: about 3.5 percent in return date, customer, store, reason and return amount
- store: 12 rows, all in the state TN
- Orphan returns: none
- cash refund + reversed charge + store credit = return amount
- net loss = return tax + fee + return shipping cost

Three of these shaped the design: see deviations 1 and 2, and the masking decision.

Checked against the workspace on: TO FILL

System tables visible in the workspace: TO FILL

Features missing or in preview: TO FILL

## Design note

Grain and entities:

- fct_returns: one row per returned item per ticket. Main fact.
- fct_refund_mix_monthly: one row per month and state
- fct_returner_risk: one row per customer and state
- vdp_top_return_reasons: one row per category and rank
- dim_store, dim_item, dim_customer, dim_date: one row per member
- dim_reason: one row per reason version (SCD Type 2)

Second source: store_sales, as a read-only lookup. It lands only the sale lines the returns refer to.

Star schema. fct_returns joins each dimension on one column:

```mermaid
erDiagram
    dim_date ||--o{ fct_returns : "date_key = return_date"
    dim_store ||--o{ fct_returns : "store_key"
    dim_item ||--o{ fct_returns : "item_key"
    dim_reason ||--o{ fct_returns : "reason_version_key"
    dim_customer ||--o{ fct_returns : "customer_token"
    dim_date ||--o{ fct_refund_mix_monthly : "date_key = return_month"
    dim_customer ||--o{ fct_returner_risk : "customer_token"
    fct_returns {
        string return_id PK
        date return_date FK
        bigint store_key FK
        string store_state "row filter"
        bigint item_key FK
        string reason_version_key FK
        string customer_token FK
        string sr_customer_sk "masked"
        decimal return_amount
        decimal net_loss
        decimal sr_refunded_cash "masked"
        boolean is_orphan_return
        boolean is_high_frequency_returner
    }
```

Row-filter dimension: store_state. Sensitive columns: customer key, customer name and the refund amounts.

## Silver contract

- Naming: business names, lower case with underscores. Keys end in _key.
- Types: keys BIGINT, dates DATE, money DECIMAL(9,2). A value that cannot be converted is a broken rule, never a silent null.
- Uniqueness: one row per ticket_number and item_key. The earliest valid copy is kept.
- History: reason is SCD Type 2 on its business effective date. Other dimensions hold the current state.

Rules on silver.returns and why each action was chosen:

- lineage_present, fail the update: a row without a source file means ingestion is broken
- valid_business_key, valid_return_date, drop: the row cannot be identified or placed in time
- valid_quantity, valid_amount, drop: the row would corrupt the totals
- unique_business_key, drop: a duplicate counts the same money twice
- known_customer, known_store, known_reason, keep and record: the loss is real even when a reference is missing

Dropped rows are kept in ops.quarantine_returns with the rules they broke. Bronze = Silver + quarantine is checked on every run.

## KPI definitions

In mv_returns:

- Return value: sum of return_amount
- Net loss: sum of net_loss
- Return count: number of return lines. Top reasons are reasons ranked by this measure.
- Net loss rate: sum of net loss divided by sum of return value
- Returns per store: return lines divided by stores that had returns, unknown store left out
- High-frequency returners: distinct customer tokens with more return trips than the threshold

In mv_refund_mix: cash, charge reversal and store credit, each as a share of everything refunded.

Ratios are ratios of sums. An average of row ratios would give a 1 dollar return the same weight as a 1,000 dollar return.

## Security model

| Group | Rows in Gold | Customer key | Customer name | Refund amounts |
|---|---|---|---|---|
| t08_admins | all states | REDACTED | REDACTED | empty |
| t08_pii_readers | entitled states | full | full | full |
| t08_analysts | entitled states | last two digits | initials | empty |
| in none of these | entitled states | REDACTED | REDACTED | empty |

- Entitlements are rows in gov.store_state_entitlements, for a user or a group. Several rows give several states, and * gives all.
- Seeing all rows and seeing identity are separate rights. Admins do not get identity by being admins.
- Consumers have access to Gold only. Silver, Bronze and gov have no grants.
- The catalog owner can always read Silver. That is a limit of a one-user workspace, not something a mask can change.

## Advanced challenges

1. Orphan returns. fct_returns.is_orphan_return is true when no sale matches ticket and item. They are kept, since the refund was paid, and are quantified on the dashboard, in saved query 3 and by the quality gate limit max_orphan_pct.
2. Returner risk. The threshold is the bundle variable returner_threshold (3), and saved query 2 takes it as a parameter. Customers appear as a salted hash, so anyone can count and follow a returner without knowing who it is. A trip is one ticket: five items on one receipt are one trip.
3. Two-tier masking. Partial identity for t08_analysts, full identity for t08_pii_readers, nothing for the rest.

## Design decisions

- Filters and masks are declared inside the pipeline SQL. Databricks documents that ALTER changes on pipeline tables can be reverted.
- Gold never reads a filtered Gold table. A refresh evaluates filters as the pipeline owner, so a filtered source could silently lose rows. The gate checks that Gold has as many rows as Silver.
- All three refund columns are masked, not only cash. They add up to the return amount, so showing two of them reveals the third.
- Refund mix has its own monthly table built from Silver. Computed on the masked columns, it would be empty for most readers.
- The reason version is chosen with the return timestamp, between __START_AT and __END_AT. Reasons change in batches 2 and 3, so reasons 1 and 2 have three versions.
- The simulator keeps all returns of one customer in twelve. Random rows would have broken each customer's history, and with it the frequency KPI.
- The bundle creates the schemas and the volume. Only the catalogs are made by hand. This way the bundle owns what it depends on and nothing has to be bound.
- Dev and prod use separate catalogs, so testing cannot damage what the dashboards show.
- Dashboards are published with individual data permissions, so each viewer's own filter and masks apply.
- Publishing: with shared permissions every viewer would see what the publisher sees, which would switch off the row filter for them.
- Power BI uses Import, because one 2X-Small warehouse and a daily quota serve everything. docs/POWER_BI.md explains what that means for security.
- The KPI dashboard filters on state and year through parameters, because KPIs such as distinct returners must be recalculated for each choice. Item category is a field filter, because it only affects tiles that can be added up.
- The quality gate checks the data and fails the job. The alert repeats the message on the data side, and the job sends its own email for a failure in any task.
- Run history is collected by a second job. As a last task of the main job it would turn a failed gate into "succeeded with failures".

## Deviations from the brief

1. Store states. Every store in the source is in TN, so a row filter on state could not be shown. The simulator gives each store business id one of TN, GA, TX or OH, and keeps the original in silver.store.source_state. If the workspace has several states, the originals are used. Trainer informed on: TO FILL
2. Orphans. The source has none, so the simulator adds 40 per batch.
3. Rows with no return date are not landed, because batches are cut by return date.
4. A third group, t08_analysts, was added for challenge 3.
5. Dev uses the catalog meridian_t08_dev. Prod uses meridian_t08, as the brief asks.
6. The dev target does not use mode: development, which would rename the schemas.
7. Two of the three refund columns are masked in addition to the one the package names.
8. Schemas and volume come from the bundle and not from the script in section 5.

Stretch goals: the alert is in after_first_run/alert.yml. The tag-driven policy is in sql/07_abac_stretch.sql and runs on a small separate table, because a policy mask and an explicit mask may not meet on one column, and a pipeline refresh fails if its owner is subject to a policy. Result: TO FILL

System tables that were not readable, and what replaced them: TO FILL from ops.system_table_access

Chart drafted by the assistant and what was corrected: TO FILL

## Documentation used

- Free Edition limitations: https://docs.databricks.com/aws/en/getting-started/free-edition-limitations
- CREATE MATERIALIZED VIEW in pipelines: https://learn.microsoft.com/en-us/azure/databricks/ldp/developer/ldp-sql-ref-create-materialized-view
- Unity Catalog with pipelines, row filters and masks: https://learn.microsoft.com/en-us/azure/databricks/ldp/unity-catalog
- Row filters and column masks: https://learn.microsoft.com/en-us/azure/databricks/data-governance/unity-catalog/filters-and-masks/manually-apply
- AUTO CDC INTO: https://docs.databricks.com/aws/en/ldp/developer/ldp-sql-ref-apply-changes-into
- Metric view YAML: https://learn.microsoft.com/en-us/azure/databricks/business-semantics/metric-views/yaml-reference
- Governed tags: https://docs.databricks.com/aws/en/admin/governed-tags/manage-governed-tags
- SET TAG: https://docs.databricks.com/aws/en/sql/language-manual/sql-ref-syntax-ddl-set-tag
- Visual data prep in production: https://docs.databricks.com/aws/en/designer/production
- Designer operators: https://docs.databricks.com/aws/en/designer/built-in-operators
- System tables: https://docs.databricks.com/aws/en/admin/system-tables/
- Jobs system tables: https://docs.databricks.com/aws/en/admin/system-tables/jobs
- CREATE POLICY: https://docs.databricks.com/aws/en/sql/language-manual/sql-ref-syntax-ddl-create-policy
- ABAC requirements: https://learn.microsoft.com/en-us/azure/databricks/data-governance/unity-catalog/abac/requirements
- Sharing dashboards: https://docs.databricks.com/aws/en/dashboards/share/share
