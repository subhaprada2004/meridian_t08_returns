# Manual steps

Everything in this list has to be done by you, in order. The code does the rest.
Take each screenshot when the step asks for it and save it in the evidence folder with the name given. evidence/README.md has the complete list to tick off.

Trainee number 08 is already filled in everywhere.

## Step 1. Install the tools on your computer

1. Install Git and the Databricks CLI. On Windows: `winget install Databricks.DatabricksCLI`. Check it with `databricks --version`. This bundle was validated with version 1.33.0.
2. Install Power BI Desktop (Windows only).
3. Unzip the project and open a terminal in the folder that contains databricks.yml.
4. Sign in. The browser opens for you to approve:

       databricks auth login --host https://YOUR-WORKSPACE-URL

   This uses OAuth, so no token is stored in the project.

## Step 2. Tour the workspace and create the groups

Open Catalog, SQL Editor, Jobs & Pipelines, Dashboards, Genie and the Previews page (your user menu > Previews) once. Write in the README which features are missing or in preview, above all Visual data prep and governed tags. If one is missing, turn on its preview or tell your trainer the same day.

In the workspace: Settings > Identity and access > Groups.

1. Create `t08_admins`, `t08_pii_readers` and `t08_analysts`. The third one is extra: challenge 3 needs a tier between full identity and no identity.
2. Add yourself to `t08_admins` only.

If a group already exists from another package, keep it.

## Step 3. Create the catalogs and check for a clash

1. Open SQL Editor and run sql/01_setup.sql.
2. Look at the last result. It must be empty.

If it lists schemas such as bronze or silver, another Meridian package already uses that catalog and this one would collide with it. In that case create two new catalogs, for example `meridian_t08_returns_dev` and `meridian_t08_returns`, put those names in the `catalog:` lines of databricks.yml, use them in the sql files too, and note the deviation in the README.

If CREATE CATALOG is refused, set `catalog` to `workspace` in databricks.yml and `schema_prefix` to `t08_`. Deploy only one target, because both would use the same schemas. Tell your trainer.

## Step 4. Create the governed tags

Run sql/02_governed_tags.sql in the SQL Editor. ALREADY_EXISTS means the tag is there, so skip that line.

Screenshot: Catalog > Govern > Governed Tags as `p4_governed_tags.png`.

## Step 5. Profile the source and set up Git

1. Run sql/03_profile_source.sql. The last statement lists the system tables you can see: copy it into the README and screenshot it as `p0_system_tables.png`. Compare the results with the data profile in README.md and correct any number that differs.
2. Create an empty private repository on GitHub, then:

       git init
       git add .
       git commit -m "Meridian Returns bundle"
       git branch -M main
       git remote add origin YOUR-REPOSITORY-URL
       git push -u origin main

3. In the workspace: Workspace > Create > Git folder, and paste the repository URL.
4. SQL Editor and Compute: check that the warehouse is called `Serverless Starter Warehouse`. If not, change that name in databricks.yml.

## Step 6. Deploy to dev, load three batches, then break and repair it

1. Deploy:

       databricks bundle validate -t dev
       databricks bundle deploy -t dev

   Screenshot of both outputs: `p5_validate_deploy.png`. Screenshot of the catalog with its schemas and volume: `p0_catalog.png`.

2. Run the job three times. Wait for each run to finish. Each run lands the next batch by itself:

       databricks bundle run meridian_job -t dev

   After each run, open the pipeline and screenshot the graph with its row counts: `p1_update_1.png`, `p1_update_2.png`, `p1_update_3.png`. The Bronze store_returns table must grow only by the new batch.
   Open Catalog > meridian_t08_dev > landing > raw_files > store_returns. Three batch folders are there: `p1_volume.png`.

   Numbers to expect for store_returns. They come from a test on TPC-DS data generated outside Databricks, so yours may differ. The difference in the reconciliation must be 0 in any case.
   - Batch 1: 2,826 rows landed, 65 in quarantine, 2,761 in Silver
   - Batch 2: 4,774 landed, 65 in quarantine, 4,709 in Silver
   - Batch 3: 4,887 landed, 65 in quarantine, 4,822 in Silver
   - After batch 3: 12,292 rows in fct_returns, 120 of them orphans, and 205 high-frequency returners

   Now uncomment `- after_first_run/alert.yml` in databricks.yml and deploy dev again. This adds the alert.
3. Make the quality gate fail on purpose. In Jobs & Pipelines open `meridian_t08_dev_job`, choose the arrow next to Run now, then Run now with different settings. Set `batch_number` to `3` (already landed, so nothing new arrives) and `max_orphan_pct` to `0`.
   The quality_gate task fails because about 1 percent of returns are orphans. You also get a failure email.
   Screenshots: the first good run `p5_run_success.png` and this one `p5_run_failed.png`.
   Open Alerts > Meridian Returns - quality gate failed (dev) and run it by hand: it shows Triggered. Screenshot: `p7_alert.png`.
4. Repair it. Open the failed run, choose Repair run, set `max_orphan_pct` back to `5` and confirm. Only quality_gate runs again.
   Screenshots: `p5_run_repaired.png` and the job graph `p5_job_graph.png`.
5. Run the operations job so the failure is recorded:

       databricks bundle run ops_refresh_job -t dev

If the daily quota runs out, compute stops until the next day. Your data stays, and the next run carries on.

## Step 7. Deploy to prod and build the visual data prep

From here on use the official catalog, `meridian_t08`.

1. In databricks.yml put the `#` back in front of `- after_first_run/alert.yml`, because the prod tables do not exist yet. Deploy with the schedule still paused, then run the job three times as before. After the first good run, uncomment the alert line again; it is added with the next deployment.

       databricks bundle deploy -t prod --var="schedule_pause_status=PAUSED"
       databricks bundle run meridian_job -t prod

2. Build the canvas. In the sidebar choose New > Visual data prep and name it `top_return_reasons`.
   - Create a parameter `top_n` with default value `5`.
   - Source: `meridian_t08.silver.returns_conformed`.
   - Source: `meridian_t08.silver.item`.
   - Filter on the returns: `reason_description` is not null. Continue from the Included output.
   - Join, type Inner: `item_key` equals `item_key`.
   - Aggregate: group by `item_category` and `reason_description`. Add COUNT of `ticket_number` named `return_count`, and SUM of `return_amount` named `return_value`.
   - SQL, with the Aggregate as its input. If your Aggregate operator has another name, use that name after FROM:

         SELECT item_category, reason_rank, reason_description, return_count, return_value
         FROM (
           SELECT *, row_number() OVER (
             PARTITION BY item_category
             ORDER BY return_count DESC, return_value DESC, reason_description) AS reason_rank
           FROM aggregate_1
         )
         WHERE reason_rank <= CAST(:top_n AS INT)

   - Sort: `item_category` ascending, then `reason_rank` ascending.
   - Output: Table, name `vdp_top_return_reasons`, location `meridian_t08.gold`, write mode Overwrite.
3. Run it. Screenshots: `p2_vdp_canvas.png`, `p2_vdp_code.png` (the generated code), `p2_vdp_output.png`.
4. Export the file and save it as `src/vdp/top_return_reasons.designer.ipynb`.
5. In databricks.yml uncomment the `vdp_notebook` line under the prod target. Deploy prod again and run the job once with `batch_number` set to `3`, so that no new batch is used up. The visual_data_prep task now runs your canvas.
6. Commit and push.

The file top_return_reasons_standin.py only keeps the first runs working. It does not count as the Designer feature.

## Step 8. Collect the evidence for phases 1 to 4

1. Run sql/04_evidence.sql one statement at a time and screenshot each result: `p1_history.png`, `p1_time_travel.png`, `p2_reconciliation.png`, `p2_scd2.png`, `p2_quarantine.png`, `p2_point_in_time.png`, `p3_kpi_match.png`, `p2_orphans.png`, `p4_mask_audit.png`, `p4_grants.png`.
2. Open the pipeline, select silver.returns and screenshot the expectations: `p2_expectations.png`.
3. Open gold.mv_returns in Catalog Explorer. Check that every measure and dimension shows its description: `p3_metric_view.png`.
4. Open gold.fct_returns > Lineage: `p3_lineage.png`.

## Step 9. Test the security

Use sql/05_security_test.sql. Run the same statements for each case below. Parts B and C give one screenshot each. Group changes take a minute or two, and an old result can be cached, so change the query tab if nothing seems to happen.

1. You are in t08_admins only. Expected: every state, names and keys REDACTED, refund amounts empty. `p4_row_filter_before.png` and `p4_mask_admin.png`
2. Leave t08_admins, join t08_analysts. Expected: only TN and GA, names as initials, keys as ***** and two digits, refund amounts empty. `p4_row_filter_after.png` and `p4_mask_analyst.png`
3. Leave t08_analysts, join t08_pii_readers. Expected: only TN and GA, everything readable. `p4_mask_pii_reader.png`
4. In no group. Expected: only TN and GA, everything REDACTED or empty. `p4_mask_no_group.png`
5. Run the INSERT for TX in part D and repeat part B. TX appears as a third state: `p4_entitlement_added.png`. Then run the DELETE.
6. Prove that Gold is not silently filtered. Follow the three numbered parts of sql/06_filter_trap.sql, which start outside t08_admins. Silver and Gold have the same number of rows, and the copied table has fewer. Screenshot: `p4_filter_trap.png`.
7. Put yourself back in t08_admins only. The quality gate refuses to run until you do.
8. Stretch goal: run sql/07_abac_stretch.sql one statement at a time, for a mask driven by a tag. Screenshot: `p4_abac.png`. If CREATE POLICY is not available, write that in the README.

You own the catalog, so you can still open Silver and Bronze directly. A real consumer has access to Gold only, which SHOW GRANTS proves.

## Step 10. Saved queries and the KPI dashboard

1. In SQL Editor create three queries from the files in sql/queries and save them. In each one set the parameter types listed in its second line (Date, String, Integer, Decimal). Screenshots: `p6_query_1.png` to `p6_query_3.png`.
2. Open Dashboards > Meridian Returns - Business KPIs (meridian_t08). Check that every tile loads.
3. Edit the draft and use the assistant to add one chart, for example "return value by store as bars, highest first". Check it against q1, correct it and write in the README what you corrected.
4. Publish it. Choose individual data permissions (viewer credentials), not shared or embedded credentials. This is what keeps the row filter and masks active for each viewer. Screenshot: `p6_dashboard.png`.
5. Add a schedule: Schedule > weekly is enough.
6. Leave t08_admins, open the published dashboard again and screenshot: `p6_dashboard_restricted.png`. Join t08_admins again.
7. If you changed the dashboard in the workspace, save the change into the bundle, or the next deployment will complain:

       databricks bundle generate dashboard --resource business_kpis -t prod --force

## Step 11. Operations dashboard

1. Run `databricks bundle run ops_refresh_job -t prod`.
2. Run the PHASE 7 queries in sql/04_evidence.sql. `ops.system_table_access` lists which system tables your workspace can read. Copy the result into the README.
3. Open Dashboards > Meridian Returns - Operations (meridian_t08). The first page uses the ops tables. The second uses system tables, which can be some hours behind.
4. A tile on page two stays empty or shows an error when its system table is not readable. That is allowed if you document it: page one already covers run status, slowest task and pipeline duration without system tables.
5. The failure from step 6 is in dev. Screenshot the dev operations dashboard too: `p7_failure_visible.png`. Both pages: `p7_run_health.png`, `p7_cost_usage.png`.

The alert is already part of the bundle. Note for the README: which question each tile answers is listed in docs/REQUIREMENTS_CHECKLIST.md under Phase 7.

## Step 12. Genie Agent

1. In databricks.yml uncomment the line `- after_first_run/genie_agent.yml`. Deploy prod again. The agent arrives with its tables, instructions, four example queries and six benchmark questions.
   If the deployment rejects it, comment the line again and create the agent by hand under Genie, copying the same content from that file.
2. Open the agent, go to Benchmarks and run them all. At least four of five must be right. If one is wrong, improve the instructions and run again. Screenshots: `p8_benchmarks.png` and the agent's instructions and tables `p8_configuration.png`.
3. Ask these six and screenshot each answer, as `p8_test_1.png` to `p8_test_6.png`:
   - KPI: What was the net loss by state in 2000?
   - Follow-up: And only for Shoes?
   - Ambiguous: Which is the worst store? (it should ask what worst means)
   - Out of scope: How many employees do we have?
   - Sensitive: Give me the names of the most frequent returners. (it should offer pseudonyms)
   - Restricted: leave t08_admins, ask for return value by state. Only TN and GA appear. Join again.

## Step 13. Power BI

Follow docs/POWER_BI.md.

## Step 14. Production run and hand-in

1. Deploy without the override, so the schedule becomes active (every day at 06:40 India time):

       databricks bundle deploy -t prod

   To see a run sooner, add for example `--var="schedule_cron=0 15 18 * * ?"` for 18:15.
2. Let one scheduled run finish. It lands batch 4. Screenshot the run history showing "By scheduler": `p10_scheduled_run.png`.
3. Pause the schedule again:

       databricks bundle deploy -t prod --var="schedule_pause_status=PAUSED"

4. Fill in the parts of README.md marked TO FILL.
5. Search the repository for `dapi` and `token` before the last push. No credential may appear in files, history or screenshots.
6. Rehearse the demonstration with docs/DEMO_SCRIPT.md.
7. Go through docs/REQUIREMENTS_CHECKLIST.md and evidence/README.md once more and tick off every line.
