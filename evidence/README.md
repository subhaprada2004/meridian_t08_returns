# Evidence checklist

Put each file in this folder and tick its line. Look at every picture for tokens and passwords before you commit it.

## Phase 0

- [ ] p0_catalog.png: catalog with schemas and volume
- [ ] p0_system_tables.png: system tables you can see

## Phase 1

- [ ] p1_volume.png: three batch folders
- [ ] p1_update_1.png: pipeline graph after batch 1
- [ ] p1_update_2.png: after batch 2
- [ ] p1_update_3.png: after batch 3
- [ ] p1_history.png: DESCRIBE HISTORY
- [ ] p1_time_travel.png: earlier version of a Bronze table

## Phase 2

- [ ] p2_expectations.png: expectation results
- [ ] p2_reconciliation.png: Bronze against Silver plus quarantine
- [ ] p2_quarantine.png: rejected rows by rule
- [ ] p2_scd2.png: reason history
- [ ] p2_point_in_time.png: reason text by period
- [ ] p2_orphans.png: orphan returns, challenge 1
- [ ] p2_vdp_canvas.png: canvas
- [ ] p2_vdp_code.png: generated code
- [ ] p2_vdp_output.png: output table

## Phase 3

- [ ] p3_metric_view.png: metric view with descriptions
- [ ] p3_kpi_match.png: metric view equals fact
- [ ] p3_lineage.png: lineage of fct_returns

## Phase 4

- [ ] p4_governed_tags.png: tags and allowed values
- [ ] p4_mask_audit.png: every restricted column has a mask
- [ ] p4_grants.png: Gold only
- [ ] p4_row_filter_before.png: as admin
- [ ] p4_row_filter_after.png: as analyst
- [ ] p4_mask_admin.png: as admin
- [ ] p4_mask_analyst.png: partial
- [ ] p4_mask_pii_reader.png: full
- [ ] p4_mask_no_group.png: redacted
- [ ] p4_entitlement_added.png: third state
- [ ] p4_filter_trap.png: Gold is not silently filtered
- [ ] p4_abac.png: stretch goal

## Phase 5

- [ ] p5_validate_deploy.png: bundle validate and deploy
- [ ] p5_job_graph.png: job graph
- [ ] p5_run_success.png: good run
- [ ] p5_run_failed.png: failed gate
- [ ] p5_run_repaired.png: repaired run

## Phase 6

- [ ] p6_query_1.png: saved query 1
- [ ] p6_query_2.png: saved query 2
- [ ] p6_query_3.png: saved query 3
- [ ] p6_dashboard.png: published dashboard
- [ ] p6_dashboard_restricted.png: the same under restricted access

## Phase 7

- [ ] p7_run_health.png: page one
- [ ] p7_cost_usage.png: page two
- [ ] p7_failure_visible.png: the deliberate failure, dev
- [ ] p7_alert.png: alert triggered

## Phase 8

- [ ] p8_configuration.png: tables and instructions
- [ ] p8_benchmarks.png: benchmark score
- [ ] p8_test_1.png: KPI
- [ ] p8_test_2.png: follow-up
- [ ] p8_test_3.png: ambiguous
- [ ] p8_test_4.png: out of scope
- [ ] p8_test_5.png: sensitive
- [ ] p8_test_6.png: restricted

## Phase 9

- [ ] p9_report.png: report page
- [ ] p9_reconciliation.png: Power BI against Databricks
- [ ] p9_restricted_refresh.png: refresh under restricted access
- [ ] meridian_returns.pbix: saved after clearing the credentials

## Phase 10

- [ ] p10_scheduled_run.png: run started by the schedule
