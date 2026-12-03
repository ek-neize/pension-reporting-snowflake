-- =====================================================================
-- 03_governance.sql
-- Total Fund Reporting & AI Analyst: governance and quarter-close controls
-- Creates the metric catalog, close-run log, published snapshots,
-- the RUN_QUARTER_CLOSE procedure and the approved REPORTING views.
-- Run top to bottom (Ctrl+A, then Ctrl+Enter) after `dbt build`.
-- =====================================================================

USE ROLE PENSION_ENGINEER;
USE WAREHOUSE PENSION_WH;
USE SCHEMA PENSION_DB.GOVERNANCE;


-- ---------------------------------------------------------------------
-- 1. METRIC CATALOG: one row per metric per version
--    effective_to IS NULL means "the current approved version"
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS METRIC_DEFINITIONS (
  metric_id          STRING,
  metric_name        STRING,
  version            STRING,
  description        STRING,
  calculation        STRING,
  unit               STRING,
  supported_rollups  STRING,   -- levels the figure may be reported at
  supported_filters  STRING,   -- filters a consumer may apply
  owner_role         STRING,   -- business owner who approves changes
  source_object      STRING,   -- where the approved figure is published
  methodology_ref    STRING,
  effective_from     DATE,
  effective_to       DATE
);

-- Load version 1.0 once (rerunning this script won't duplicate it)
INSERT INTO METRIC_DEFINITIONS
SELECT * FROM (
  SELECT 'market_value' AS metric_id, 'Market value' AS metric_name, '1.0' AS version,
         'What the fund''s holdings are worth at the close of a business day, in CAD.' AS description,
         'SUM(market_value_cad) at end of day' AS calculation,
         'CAD' AS unit, 'sleeve, fund' AS supported_rollups, 'reporting date, sleeve' AS supported_filters,
         'Investment Operations' AS owner_role, 'REPORTING.V_QUARTERLY_PERFORMANCE' AS source_object,
         'docs/methodology.md' AS methodology_ref,
         TO_DATE('2026-07-01') AS effective_from, CAST(NULL AS DATE) AS effective_to
  UNION ALL
  SELECT 'asset_allocation', 'Asset allocation', '1.0',
         'Each sleeve''s share of total fund market value on a date.',
         'sleeve market value / fund market value',
         'percent', 'sleeve', 'reporting date, sleeve',
         'Total Fund Management', 'Lesson 6 (planned)', 'docs/methodology.md',
         TO_DATE('2026-07-01'), NULL
  UNION ALL
  SELECT 'quarterly_twr', 'Quarterly time-weighted return', '1.0',
         'Fund return for the quarter with the effect of cash-flow size and timing removed.',
         'Daily r = MV_end / (MV_start + cash_flow) - 1, cash flows at start of day; quarter = product of (1 + r) - 1',
         'percent', 'fund', 'quarter',
         'Performance Measurement', 'REPORTING.V_QUARTERLY_PERFORMANCE', 'docs/methodology.md',
         TO_DATE('2026-07-01'), NULL
  UNION ALL
  SELECT 'benchmark_return', 'Policy benchmark return', '1.0',
         'Return from passively holding the policy mix: 25% S&P/TSX, 40% MSCI World ex Canada (CAD), 35% FTSE Canada Universe Bond.',
         'Monthly = SUM(policy_weight x index monthly return), rebalanced monthly; quarter = product of (1 + monthly) - 1',
         'percent', 'fund', 'quarter',
         'Performance Measurement', 'REPORTING.V_QUARTERLY_PERFORMANCE', 'docs/methodology.md',
         TO_DATE('2026-07-01'), NULL
  UNION ALL
  SELECT 'active_return_bps', 'Active return', '1.0',
         'Value added by active decisions relative to the policy benchmark.',
         '(quarterly_twr - benchmark_return) x 10,000, arithmetic difference',
         'basis points', 'fund', 'quarter',
         'Performance Measurement', 'REPORTING.V_QUARTERLY_PERFORMANCE', 'docs/methodology.md',
         TO_DATE('2026-07-01'), NULL
) v
WHERE NOT EXISTS (SELECT 1 FROM METRIC_DEFINITIONS m
                  WHERE m.metric_id = v.metric_id AND m.version = v.version);


-- ---------------------------------------------------------------------
-- 2. CLOSE LOG: every check result from every close run, kept forever
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS CLOSE_CHECK_RESULTS (
  run_id          STRING,
  quarter_label   STRING,
  check_name      STRING,
  check_category  STRING,
  observed_value  FLOAT,
  threshold       STRING,
  status          STRING,
  checked_at      TIMESTAMP_LTZ
);

CREATE TABLE IF NOT EXISTS CLOSE_RUNS (
  run_id          STRING,
  quarter_label   STRING,
  status          STRING,       -- PUBLISHED or BLOCKED
  checks_run      INTEGER,
  checks_failed   INTEGER,
  snapshot_id     STRING,       -- NULL when blocked
  run_at          TIMESTAMP_LTZ,
  run_by          STRING
);


-- ---------------------------------------------------------------------
-- 3. PUBLISHED SNAPSHOTS: frozen copies of approved results.
--    Rows are only ever added, never updated, so every figure ever
--    shown to an executive can be reproduced.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS PUBLISHED_QUARTERLY_PERFORMANCE (
  snapshot_id        STRING,
  quarter_label      STRING,
  period_end_date    DATE,
  business_days      INTEGER,
  fund_return        FLOAT,
  benchmark_return   FLOAT,
  active_return_bps  FLOAT,
  definition_set     STRING,    -- metric versions in force at publication
  published_at       TIMESTAMP_LTZ,
  published_by       STRING
);


-- ---------------------------------------------------------------------
-- 4. THE CLOSE: run every check, publish only if all of them pass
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

  -- Step 2: block if anything failed, or if there is nothing to publish
  IF (v_checks = 0 OR v_failed > 0 OR v_rows <> 1) THEN
    INSERT INTO PENSION_DB.GOVERNANCE.CLOSE_RUNS
    SELECT :v_run_id, :P_QUARTER, 'BLOCKED', :v_checks, :v_failed,
           NULL, CURRENT_TIMESTAMP(), CURRENT_USER();
    RETURN 'BLOCKED: ' || v_failed || ' of ' || v_checks || ' checks failed for '
           || P_QUARTER || '. Run ID ' || v_run_id
           || '. The last approved snapshot is still the one being reported.';
  END IF;

  -- Step 3: publish a frozen snapshot with the metric versions in force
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

    INSERT INTO PENSION_DB.GOVERNANCE.CLOSE_RUNS
    SELECT :v_run_id, :P_QUARTER, 'PUBLISHED', :v_checks, 0,
           :v_snapshot, CURRENT_TIMESTAMP(), CURRENT_USER();
  COMMIT;

  RETURN 'PUBLISHED: ' || P_QUARTER || ' as snapshot ' || v_snapshot
         || ' (' || v_checks || ' of ' || v_checks || ' checks passed).';
END;
$$;


-- ---------------------------------------------------------------------
-- 5. APPROVED REPORTING VIEWS: the only objects Power BI and the
--    assistant can read (PENSION_REPORT_READER has SELECT on future
--    views in REPORTING, granted in 01_setup.sql)
-- ---------------------------------------------------------------------
USE SCHEMA PENSION_DB.REPORTING;

-- Latest approved snapshot for each quarter
CREATE OR REPLACE VIEW V_QUARTERLY_PERFORMANCE AS
SELECT
  quarter_label,
  period_end_date,
  business_days,
  ROUND(fund_return * 100, 4)      AS fund_return_pct,
  ROUND(benchmark_return * 100, 4) AS benchmark_return_pct,
  ROUND(active_return_bps, 1)      AS active_return_bps,
  snapshot_id,
  published_at,
  definition_set
FROM PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE
QUALIFY ROW_NUMBER() OVER (PARTITION BY quarter_label ORDER BY published_at DESC) = 1;

-- The single "as of" stamp both interfaces display
CREATE OR REPLACE VIEW V_LAST_APPROVED_SNAPSHOT AS
SELECT
  snapshot_id,
  quarter_label,
  period_end_date AS reporting_date,
  published_at
FROM PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE
QUALIFY ROW_NUMBER() OVER (ORDER BY period_end_date DESC, published_at DESC) = 1;

-- Outcome of the most recent close run for each quarter
CREATE OR REPLACE VIEW V_CLOSE_STATUS AS
SELECT quarter_label, status, checks_run, checks_failed, snapshot_id, run_at, run_id
FROM PENSION_DB.GOVERNANCE.CLOSE_RUNS
QUALIFY ROW_NUMBER() OVER (PARTITION BY quarter_label ORDER BY run_at DESC) = 1;

-- Current approved metric definitions (the assistant retrieves these)
CREATE OR REPLACE VIEW V_METRIC_DEFINITIONS AS
SELECT metric_id, metric_name, version, description, calculation, unit,
       supported_rollups, supported_filters, owner_role, source_object,
       methodology_ref, effective_from
FROM PENSION_DB.GOVERNANCE.METRIC_DEFINITIONS
WHERE effective_to IS NULL;
