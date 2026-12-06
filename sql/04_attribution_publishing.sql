-- =====================================================================
-- 04_attribution_publishing.sql
-- Total Fund Reporting & AI Analyst: publish attribution and asset mix
-- Adds snapshot tables for attribution and allocation, versions the
-- metric catalog, upgrades RUN_QUARTER_CLOSE to publish all three
-- results together, and adds the REPORTING views Power BI will use.
-- Run top to bottom (Ctrl+A, then Ctrl+Enter) after `dbt build`.
-- =====================================================================

USE ROLE PENSION_ENGINEER;
USE WAREHOUSE PENSION_WH;
USE SCHEMA PENSION_DB.GOVERNANCE;


-- ---------------------------------------------------------------------
-- 1. SNAPSHOT TABLES for attribution and asset allocation
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS PUBLISHED_ATTRIBUTION (
  snapshot_id      STRING,
  quarter_label    STRING,
  sleeve_code      STRING,
  sleeve_name      STRING,
  allocation_bps   FLOAT,
  selection_bps    FLOAT,
  interaction_bps  FLOAT,
  total_bps        FLOAT,
  published_at     TIMESTAMP_LTZ
);

CREATE TABLE IF NOT EXISTS PUBLISHED_ASSET_ALLOCATION (
  snapshot_id       STRING,
  quarter_label     STRING,
  as_of_date        DATE,
  sleeve_code       STRING,
  sleeve_name       STRING,
  market_value_cad  NUMBER(18,2),
  actual_weight     FLOAT,
  policy_weight     FLOAT,
  active_weight     FLOAT,
  published_at      TIMESTAMP_LTZ
);


-- ---------------------------------------------------------------------
-- 2. METRIC CATALOG: version asset_allocation and add attribution metrics
--    Never edit a definition in place: close the old version, add a new one.
-- ---------------------------------------------------------------------
UPDATE METRIC_DEFINITIONS
SET effective_to = DATEADD(day, -1, CURRENT_DATE())   -- 1.0 ends the day before 1.1 starts
WHERE metric_id = 'asset_allocation' AND version = '1.0' AND effective_to IS NULL
  AND NOT EXISTS (SELECT 1 FROM METRIC_DEFINITIONS
                  WHERE metric_id = 'asset_allocation' AND version = '1.1');

INSERT INTO METRIC_DEFINITIONS
SELECT * FROM (
  SELECT 'asset_allocation' AS metric_id, 'Asset allocation' AS metric_name, '1.1' AS version,
         'Each sleeve''s share of total fund market value at quarter-end, compared with its policy weight.' AS description,
         'actual_weight = sleeve market value / fund market value; active_weight = actual_weight - policy_weight' AS calculation,
         'percent' AS unit, 'sleeve' AS supported_rollups, 'quarter, sleeve' AS supported_filters,
         'Total Fund Management' AS owner_role, 'REPORTING.V_ASSET_ALLOCATION' AS source_object,
         'docs/methodology.md' AS methodology_ref,
         CURRENT_DATE() AS effective_from, CAST(NULL AS DATE) AS effective_to
  UNION ALL
  SELECT 'allocation_effect_bps', 'Allocation effect', '1.0',
         'Active return from holding more or less of each sleeve than its policy weight.',
         'Monthly (w - W) x (b - B), Brinson-Fachler; linked across months with Carino factors',
         'basis points', 'sleeve, fund', 'quarter, sleeve',
         'Performance Measurement', 'REPORTING.V_ATTRIBUTION', 'docs/methodology.md',
         CURRENT_DATE(), NULL
  UNION ALL
  SELECT 'selection_effect_bps', 'Selection effect', '1.0',
         'Active return from each sleeve beating or trailing its own benchmark index.',
         'Monthly W x (r - b), Brinson-Fachler; linked across months with Carino factors',
         'basis points', 'sleeve, fund', 'quarter, sleeve',
         'Performance Measurement', 'REPORTING.V_ATTRIBUTION', 'docs/methodology.md',
         CURRENT_DATE(), NULL
  UNION ALL
  SELECT 'interaction_effect_bps', 'Interaction effect', '1.0',
         'Active return from the overlap of allocation and selection decisions.',
         'Monthly (w - W) x (r - b), Brinson-Fachler; linked across months with Carino factors',
         'basis points', 'sleeve, fund', 'quarter, sleeve',
         'Performance Measurement', 'REPORTING.V_ATTRIBUTION', 'docs/methodology.md',
         CURRENT_DATE(), NULL
) v
WHERE NOT EXISTS (SELECT 1 FROM METRIC_DEFINITIONS m
                  WHERE m.metric_id = v.metric_id AND m.version = v.version);


-- ---------------------------------------------------------------------
-- 3. THE CLOSE, upgraded: performance, attribution and asset mix are
--    published together under one snapshot ID, or not at all
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE RUN_QUARTER_CLOSE(P_QUARTER VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_run_id    VARCHAR DEFAULT UUID_STRING();
  v_snapshot  VARCHAR DEFAULT NULL;
  v_defs      VARCHAR;
  v_checks    INTEGER DEFAULT 0;
  v_failed    INTEGER DEFAULT 0;
  v_rows      INTEGER DEFAULT 0;
  v_attr      INTEGER DEFAULT 0;
BEGIN
  -- Step 1: record every check result for this run
  INSERT INTO PENSION_DB.GOVERNANCE.CLOSE_CHECK_RESULTS
  SELECT :v_run_id, quarter_label, check_name, check_category,
         observed_value, threshold, status, CURRENT_TIMESTAMP()
  FROM PENSION_DB.ANALYTICS.CTL_CLOSE_CHECKS
  WHERE quarter_label = :P_QUARTER;

  SELECT COUNT(*), COUNT_IF(status <> 'PASS')
    INTO :v_checks, :v_failed
  FROM PENSION_DB.GOVERNANCE.CLOSE_CHECK_RESULTS
  WHERE run_id = :v_run_id;

  SELECT COUNT(*) INTO :v_rows
  FROM PENSION_DB.ANALYTICS.MART_QUARTERLY_PERFORMANCE
  WHERE quarter_label = :P_QUARTER;

  SELECT COUNT(*) INTO :v_attr
  FROM PENSION_DB.ANALYTICS.MART_ATTRIBUTION
  WHERE quarter_label = :P_QUARTER;

  -- Step 2: block if anything failed, or if anything is missing
  IF (v_checks = 0 OR v_failed > 0 OR v_rows <> 1 OR v_attr = 0) THEN
    INSERT INTO PENSION_DB.GOVERNANCE.CLOSE_RUNS
    SELECT :v_run_id, :P_QUARTER, 'BLOCKED', :v_checks, :v_failed,
           NULL, CURRENT_TIMESTAMP(), CURRENT_USER();
    RETURN 'BLOCKED: ' || v_failed || ' of ' || v_checks || ' checks failed for '
           || P_QUARTER || '. Run ID ' || v_run_id
           || '. The last approved snapshot is still the one being reported.';
  END IF;

  -- Step 3: publish one snapshot covering all three results
  v_snapshot := 'SNP-' || REPLACE(P_QUARTER, ' ', '-') || '-'
                || TO_CHAR(CURRENT_TIMESTAMP(), 'YYYYMMDD-HH24MISS');

  SELECT LISTAGG(metric_id || ' v' || version, ', ') WITHIN GROUP (ORDER BY metric_id)
    INTO :v_defs
  FROM PENSION_DB.GOVERNANCE.METRIC_DEFINITIONS
  WHERE effective_to IS NULL;

  BEGIN TRANSACTION;
    INSERT INTO PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE
    SELECT :v_snapshot, quarter_label, period_end_date, business_days,
           fund_return, benchmark_return, active_return_bps,
           :v_defs, CURRENT_TIMESTAMP(), CURRENT_USER()
    FROM PENSION_DB.ANALYTICS.MART_QUARTERLY_PERFORMANCE
    WHERE quarter_label = :P_QUARTER;

    INSERT INTO PENSION_DB.GOVERNANCE.PUBLISHED_ATTRIBUTION
    SELECT :v_snapshot, quarter_label, sleeve_code, sleeve_name,
           allocation_bps, selection_bps, interaction_bps, total_bps,
           CURRENT_TIMESTAMP()
    FROM PENSION_DB.ANALYTICS.MART_ATTRIBUTION
    WHERE quarter_label = :P_QUARTER;

    INSERT INTO PENSION_DB.GOVERNANCE.PUBLISHED_ASSET_ALLOCATION
    SELECT :v_snapshot, quarter_label, as_of_date, sleeve_code, sleeve_name,
           market_value_cad, actual_weight, policy_weight, active_weight,
           CURRENT_TIMESTAMP()
    FROM PENSION_DB.ANALYTICS.MART_ASSET_ALLOCATION
    WHERE quarter_label = :P_QUARTER;

    INSERT INTO PENSION_DB.GOVERNANCE.CLOSE_RUNS
    SELECT :v_run_id, :P_QUARTER, 'PUBLISHED', :v_checks, 0,
           :v_snapshot, CURRENT_TIMESTAMP(), CURRENT_USER();
  COMMIT;

  RETURN 'PUBLISHED: ' || P_QUARTER || ' as snapshot ' || v_snapshot
         || ' (' || v_checks || ' of ' || v_checks || ' checks passed).';
END;
$$;


-- ---------------------------------------------------------------------
-- 4. REPORTING VIEWS: every view follows the same snapshot as
--    V_QUARTERLY_PERFORMANCE, so all figures on a page always match
-- ---------------------------------------------------------------------
USE SCHEMA PENSION_DB.REPORTING;

-- Attribution by sleeve. Exact values: reports round for display, never
-- before adding up, so a table's total always matches the headline.
CREATE OR REPLACE VIEW V_ATTRIBUTION AS
SELECT
  a.quarter_label,
  a.sleeve_code,
  a.sleeve_name,
  a.allocation_bps,
  a.selection_bps,
  a.interaction_bps,
  a.total_bps,
  a.snapshot_id,
  a.published_at
FROM PENSION_DB.GOVERNANCE.PUBLISHED_ATTRIBUTION a
JOIN PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE q
  ON q.snapshot_id = a.snapshot_id;

-- Attribution by effect, for a waterfall chart: Allocation, Selection, Interaction.
-- Sums the EXACT published effects and rounds only at the end: adding
-- already-rounded sleeve values would let rounding errors accumulate.
CREATE OR REPLACE VIEW V_ATTRIBUTION_SUMMARY AS
WITH a AS (
  SELECT p.*
  FROM PENSION_DB.GOVERNANCE.PUBLISHED_ATTRIBUTION p
  JOIN PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE q
    ON q.snapshot_id = p.snapshot_id
)
SELECT quarter_label, 1 AS sort_order, 'Allocation' AS effect,
       ROUND(SUM(allocation_bps), 2) AS effect_bps, snapshot_id
FROM a GROUP BY quarter_label, snapshot_id
UNION ALL
SELECT quarter_label, 2, 'Selection', ROUND(SUM(selection_bps), 2), snapshot_id
FROM a GROUP BY quarter_label, snapshot_id
UNION ALL
SELECT quarter_label, 3, 'Interaction', ROUND(SUM(interaction_bps), 2), snapshot_id
FROM a GROUP BY quarter_label, snapshot_id;

-- Quarter-end asset mix against policy
CREATE OR REPLACE VIEW V_ASSET_ALLOCATION AS
SELECT
  a.quarter_label,
  a.as_of_date,
  a.sleeve_code,
  a.sleeve_name,
  a.market_value_cad,
  ROUND(a.actual_weight * 100, 2) AS actual_weight_pct,
  ROUND(a.policy_weight * 100, 2) AS policy_weight_pct,
  ROUND(a.active_weight * 100, 2) AS active_weight_pct,
  a.snapshot_id,
  a.published_at
FROM PENSION_DB.GOVERNANCE.PUBLISHED_ASSET_ALLOCATION a
JOIN PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE q
  ON q.snapshot_id = a.snapshot_id;
