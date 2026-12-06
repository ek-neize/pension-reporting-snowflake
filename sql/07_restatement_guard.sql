-- =====================================================================
-- 07_restatement_guard.sql  (Lesson 8.2)
-- A published quarter can never be changed silently.
--   1. Published records become APPEND-ONLY: the engineer role can add
--      rows but can no longer UPDATE, DELETE or TRUNCATE them.
--   2. The close procedure REFUSES to republish a quarter unless it is a
--      formal restatement: a reason, and an approver who is not the
--      person running it (four-eyes rule).
--   3. Every restatement attempt, accepted or refused, is logged.
-- This script REPLACES the RUN_QUARTER_CLOSE procedure from 03/04.
-- Run sections 1-3 with "Run all"; run the tests in section 4 one by one.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. THE RESTATEMENT LOG
-- ---------------------------------------------------------------------
USE ROLE PENSION_ENGINEER;
USE WAREHOUSE PENSION_WH;
USE SCHEMA PENSION_DB.GOVERNANCE;

CREATE TABLE IF NOT EXISTS RESTATEMENTS (
  request_id                  STRING,
  quarter_label               STRING,
  status                      STRING,   -- RESTATED or REFUSED
  prior_snapshot_id           STRING,
  new_snapshot_id             STRING,   -- NULL when refused
  reason                      STRING,
  approved_by                 STRING,
  requested_by                STRING,
  requested_at                TIMESTAMP_LTZ,
  fund_return_change_bps      FLOAT,
  active_return_change_bps    FLOAT,
  max_attribution_change_bps  FLOAT,
  message                     STRING
);

-- ---------------------------------------------------------------------
-- 2. APPEND-ONLY RECORDS: move ownership to a records role, then give
--    the engineer back only SELECT and INSERT. An owner can always
--    change or delete its own tables, so the engineer must not own them.
-- ---------------------------------------------------------------------
USE ROLE SECURITYADMIN;
CREATE ROLE IF NOT EXISTS PENSION_RECORDS_OWNER
  COMMENT = 'Owns the published and audit tables; nobody works as this role day to day';
GRANT ROLE PENSION_RECORDS_OWNER TO ROLE SYSADMIN;

GRANT OWNERSHIP ON TABLE PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE TO ROLE PENSION_RECORDS_OWNER COPY CURRENT GRANTS;
GRANT OWNERSHIP ON TABLE PENSION_DB.GOVERNANCE.PUBLISHED_ATTRIBUTION           TO ROLE PENSION_RECORDS_OWNER COPY CURRENT GRANTS;
GRANT OWNERSHIP ON TABLE PENSION_DB.GOVERNANCE.PUBLISHED_ASSET_ALLOCATION      TO ROLE PENSION_RECORDS_OWNER COPY CURRENT GRANTS;
GRANT OWNERSHIP ON TABLE PENSION_DB.GOVERNANCE.CLOSE_RUNS                      TO ROLE PENSION_RECORDS_OWNER COPY CURRENT GRANTS;
GRANT OWNERSHIP ON TABLE PENSION_DB.GOVERNANCE.CLOSE_CHECK_RESULTS             TO ROLE PENSION_RECORDS_OWNER COPY CURRENT GRANTS;
GRANT OWNERSHIP ON TABLE PENSION_DB.GOVERNANCE.RESTATEMENTS                    TO ROLE PENSION_RECORDS_OWNER COPY CURRENT GRANTS;

GRANT SELECT, INSERT ON TABLE PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE TO ROLE PENSION_ENGINEER;
GRANT SELECT, INSERT ON TABLE PENSION_DB.GOVERNANCE.PUBLISHED_ATTRIBUTION           TO ROLE PENSION_ENGINEER;
GRANT SELECT, INSERT ON TABLE PENSION_DB.GOVERNANCE.PUBLISHED_ASSET_ALLOCATION      TO ROLE PENSION_ENGINEER;
GRANT SELECT, INSERT ON TABLE PENSION_DB.GOVERNANCE.CLOSE_RUNS                      TO ROLE PENSION_ENGINEER;
GRANT SELECT, INSERT ON TABLE PENSION_DB.GOVERNANCE.CLOSE_CHECK_RESULTS             TO ROLE PENSION_ENGINEER;
GRANT SELECT, INSERT ON TABLE PENSION_DB.GOVERNANCE.RESTATEMENTS                    TO ROLE PENSION_ENGINEER;

-- ---------------------------------------------------------------------
-- 3. THE GUARDED CLOSE PROCEDURE
--    RUN_QUARTER_CLOSE('Q3 2026')                       first publication
--    RUN_QUARTER_CLOSE('Q3 2026', '<reason>', '<who>')  formal restatement
-- ---------------------------------------------------------------------
USE ROLE PENSION_ENGINEER;
USE SCHEMA PENSION_DB.GOVERNANCE;

-- Remove the old one-argument version, or the two would clash
DROP PROCEDURE IF EXISTS RUN_QUARTER_CLOSE(VARCHAR);

CREATE OR REPLACE PROCEDURE RUN_QUARTER_CLOSE(
  P_QUARTER  VARCHAR,
  P_REASON   VARCHAR DEFAULT NULL,
  P_APPROVER VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_run_id    VARCHAR DEFAULT UUID_STRING();
  v_snapshot  VARCHAR DEFAULT NULL;
  v_prior     VARCHAR DEFAULT NULL;
  v_defs      VARCHAR;
  v_msg       VARCHAR;
  v_checks    INTEGER DEFAULT 0;
  v_failed    INTEGER DEFAULT 0;
  v_rows      INTEGER DEFAULT 0;
  v_attr      INTEGER DEFAULT 0;
  v_fund_chg  FLOAT   DEFAULT 0;
  v_act_chg   FLOAT   DEFAULT 0;
  v_attr_chg  FLOAT   DEFAULT 0;
BEGIN
  -- Step 0: is this quarter already published?
  SELECT MAX_BY(snapshot_id, published_at) INTO :v_prior
  FROM PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE
  WHERE quarter_label = :P_QUARTER;

  IF (v_prior IS NOT NULL) THEN
    v_msg := NULL;
    IF (NULLIF(TRIM(P_REASON), '') IS NULL OR NULLIF(TRIM(P_APPROVER), '') IS NULL) THEN
      v_msg := P_QUARTER || ' is already published as ' || v_prior
               || '. A published quarter is never replaced silently: a restatement needs a reason and an approver.';
    ELSEIF (UPPER(TRIM(P_APPROVER)) = UPPER(CURRENT_USER())) THEN
      v_msg := 'The approver must be a different person from the one running the restatement (four-eyes rule).';
    END IF;
    IF (v_msg IS NOT NULL) THEN
      INSERT INTO PENSION_DB.GOVERNANCE.RESTATEMENTS
      SELECT :v_run_id, :P_QUARTER, 'REFUSED', :v_prior, NULL, :P_REASON, :P_APPROVER,
             CURRENT_USER(), CURRENT_TIMESTAMP(), NULL, NULL, NULL, :v_msg;
      RETURN 'REFUSED: ' || v_msg;
    END IF;
  END IF;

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

  -- Step 2b: a restatement must actually change something
  IF (v_prior IS NOT NULL) THEN
    SELECT (m.fund_return - p.fund_return) * 10000,
           m.active_return_bps - p.active_return_bps
      INTO :v_fund_chg, :v_act_chg
    FROM PENSION_DB.ANALYTICS.MART_QUARTERLY_PERFORMANCE m
    JOIN PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE p
      ON p.quarter_label = m.quarter_label AND p.snapshot_id = :v_prior
    WHERE m.quarter_label = :P_QUARTER;

    SELECT COALESCE(MAX(GREATEST(
             ABS(COALESCE(m.allocation_bps, 0)  - COALESCE(p.allocation_bps, 0)),
             ABS(COALESCE(m.selection_bps, 0)   - COALESCE(p.selection_bps, 0)),
             ABS(COALESCE(m.interaction_bps, 0) - COALESCE(p.interaction_bps, 0)))), 0)
      INTO :v_attr_chg
    FROM (SELECT * FROM PENSION_DB.ANALYTICS.MART_ATTRIBUTION WHERE quarter_label = :P_QUARTER) m
    FULL OUTER JOIN (SELECT * FROM PENSION_DB.GOVERNANCE.PUBLISHED_ATTRIBUTION WHERE snapshot_id = :v_prior) p
      ON p.sleeve_code = m.sleeve_code;

    IF (ABS(v_fund_chg) < 1e-9 AND ABS(v_act_chg) < 1e-9 AND v_attr_chg < 1e-9) THEN
      v_msg := 'Nothing to restate: the current figures for ' || P_QUARTER
               || ' are identical to snapshot ' || v_prior || '.';
      INSERT INTO PENSION_DB.GOVERNANCE.RESTATEMENTS
      SELECT :v_run_id, :P_QUARTER, 'REFUSED', :v_prior, NULL, :P_REASON, :P_APPROVER,
             CURRENT_USER(), CURRENT_TIMESTAMP(), 0, 0, 0, :v_msg;
      RETURN 'REFUSED: ' || v_msg;
    END IF;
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

    IF (v_prior IS NOT NULL) THEN
      INSERT INTO PENSION_DB.GOVERNANCE.RESTATEMENTS
      SELECT :v_run_id, :P_QUARTER, 'RESTATED', :v_prior, :v_snapshot, :P_REASON, :P_APPROVER,
             CURRENT_USER(), CURRENT_TIMESTAMP(), :v_fund_chg, :v_act_chg, :v_attr_chg,
             'Restated: replaces ' || :v_prior;
    END IF;
  COMMIT;

  IF (v_prior IS NOT NULL) THEN
    RETURN 'RESTATED: ' || P_QUARTER || ' as snapshot ' || v_snapshot || ', replacing ' || v_prior
           || '. Fund return changed by ' || TO_VARCHAR(ROUND(v_fund_chg, 2)) || ' bps; active return by '
           || TO_VARCHAR(ROUND(v_act_chg, 2)) || ' bps. Approved by ' || P_APPROVER || '.';
  END IF;
  RETURN 'PUBLISHED: ' || P_QUARTER || ' as snapshot ' || v_snapshot
         || ' (' || v_checks || ' of ' || v_checks || ' checks passed).';
END;
$$;


-- =====================================================================
-- 4. TESTS: run each statement on its own (click inside it, Ctrl+Enter)
-- =====================================================================

-- 4a. Rerun the close for an already-published quarter
--     expect: REFUSED ... already published ... needs a reason and an approver
CALL RUN_QUARTER_CLOSE('Q3 2026');

-- 4b. Try to approve your own restatement
--     expect: REFUSED ... four-eyes rule
SET me = CURRENT_USER();
CALL RUN_QUARTER_CLOSE('Q3 2026', 'Testing self-approval', $me);

-- 4c. A properly approved restatement, but nothing has changed
--     expect: REFUSED: Nothing to restate ... identical to snapshot SNP-Q3-2026-...
CALL RUN_QUARTER_CLOSE('Q3 2026', 'Re-run after month-end review', 'CIO_DELEGATE');

-- 4d. Try to change or remove a published figure directly
--     expect: both fail with "Insufficient privileges"
UPDATE PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE SET fund_return = 0.02 WHERE quarter_label = 'Q3 2026';
DELETE FROM PENSION_DB.GOVERNANCE.PUBLISHED_QUARTERLY_PERFORMANCE WHERE quarter_label = 'Q3 2026';

-- 4e. The audit log: expect 3 REFUSED rows (4a, 4b, 4c)
SELECT requested_at, status, prior_snapshot_id, reason, approved_by, requested_by, message
FROM PENSION_DB.GOVERNANCE.RESTATEMENTS
ORDER BY requested_at;

-- 4f. Reporting is untouched: expect Q3 2026 | 1.6765 | the same snapshot as before
SELECT quarter_label, fund_return_pct, active_return_bps, snapshot_id
FROM PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE;
