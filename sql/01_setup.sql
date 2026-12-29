-- Run once in the SQL Editor, before the first deployment.
-- The bundle creates the schemas and the volume, so only the catalogs are made here.

SELECT current_user() AS me, current_version() AS dbsql_version;
SHOW SCHEMAS IN samples;

CREATE CATALOG IF NOT EXISTS meridian_t08_dev
  COMMENT 'Project Meridian capstone, trainee 08, development target';
CREATE CATALOG IF NOT EXISTS meridian_t08
  COMMENT 'Project Meridian capstone, trainee 08';

-- Must return nothing. If schemas named bronze, silver and so on are listed, another
-- Meridian package already uses this catalog: see step 3 of MANUAL_STEPS.md.
SELECT catalog_name, schema_name FROM system.information_schema.schemata
WHERE catalog_name IN ('meridian_t08_dev', 'meridian_t08')
  AND schema_name NOT IN ('default', 'information_schema');
