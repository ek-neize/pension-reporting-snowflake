-- =====================================================================
-- 06_semantic_view.sql  (Lesson 8.1)
-- A Snowflake Semantic View over the APPROVED reporting views:
-- metrics, dimensions and their business names defined once, inside
-- Snowflake, for BI tools, SQL users and AI (Cortex Analyst) alike.
-- Run with "Run all" (Ctrl+Shift+Enter).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. PRIVILEGE: let the engineer role create semantic views in REPORTING
--    (harmless if the role already owns the schema)
-- ---------------------------------------------------------------------
USE ROLE SECURITYADMIN;
GRANT CREATE SEMANTIC VIEW ON SCHEMA PENSION_DB.REPORTING TO ROLE PENSION_ENGINEER;

USE ROLE PENSION_ENGINEER;
USE WAREHOUSE PENSION_WH;
USE SCHEMA PENSION_DB.REPORTING;

-- ---------------------------------------------------------------------
-- 2. THE SEMANTIC VIEW
--    Built only on REPORTING views, so it can never show an unapproved
--    figure. Clause order matters: TABLES, RELATIONSHIPS, DIMENSIONS, METRICS.
-- ---------------------------------------------------------------------
CREATE OR REPLACE SEMANTIC VIEW SV_TOTAL_FUND

  TABLES (
    perf  AS PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE
          PRIMARY KEY (quarter_label)
          COMMENT = 'Approved quarterly fund and benchmark returns, one row per quarter',
    attr  AS PENSION_DB.REPORTING.V_ATTRIBUTION
          PRIMARY KEY (quarter_label, sleeve_code)
          COMMENT = 'Approved Brinson-Fachler attribution by sleeve, exact (unrounded) values',
    alloc AS PENSION_DB.REPORTING.V_ASSET_ALLOCATION
          PRIMARY KEY (quarter_label, sleeve_code)
          COMMENT = 'Approved quarter-end asset mix against policy, by sleeve'
  )

  RELATIONSHIPS (
    attribution_to_quarter AS attr  (quarter_label) REFERENCES perf,
    allocation_to_quarter  AS alloc (quarter_label) REFERENCES perf
  )

  DIMENSIONS (
    perf.quarter          AS quarter_label
      WITH SYNONYMS = ('period', 'reporting quarter')
      COMMENT = 'Quarter label, e.g. Q3 2026',
    perf.reporting_date   AS period_end_date
      COMMENT = 'Last day of the quarter',
    perf.snapshot         AS snapshot_id
      COMMENT = 'Approved snapshot the figures come from',
    attr.sleeve           AS sleeve_name
      WITH SYNONYMS = ('asset class', 'sleeve name')
      COMMENT = 'Canadian Equities, Global Equities or Fixed Income',
    alloc.sleeve          AS sleeve_name
      WITH SYNONYMS = ('asset class', 'sleeve name')
      COMMENT = 'Canadian Equities, Global Equities or Fixed Income'
  )

  METRICS (
    -- One value per quarter: always report by quarter
    perf.fund_return_pct       AS MAX(fund_return_pct)
      WITH SYNONYMS = ('fund return', 'TWR', 'time-weighted return')
      COMMENT = 'quarterly_twr v1.0, in percent. One value per quarter.',
    perf.benchmark_return_pct  AS MAX(benchmark_return_pct)
      WITH SYNONYMS = ('benchmark return', 'policy benchmark')
      COMMENT = 'benchmark_return v1.0, in percent. One value per quarter.',
    perf.active_return_bps     AS MAX(active_return_bps)
      WITH SYNONYMS = ('active return', 'excess return', 'value added')
      COMMENT = 'active_return_bps v1.0: fund minus benchmark, in basis points.',

    -- Attribution: sum the EXACT sleeve values, round once at the end
    attr.allocation_effect_bps  AS ROUND(SUM(allocation_bps), 1)
      WITH SYNONYMS = ('allocation effect', 'asset allocation effect')
      COMMENT = 'allocation_effect_bps v1.0. Sums exact values, rounds after summing.',
    attr.selection_effect_bps   AS ROUND(SUM(selection_bps), 1)
      WITH SYNONYMS = ('selection effect', 'security selection')
      COMMENT = 'selection_effect_bps v1.0. Sums exact values, rounds after summing.',
    attr.interaction_effect_bps AS ROUND(SUM(interaction_bps), 1)
      WITH SYNONYMS = ('interaction effect')
      COMMENT = 'interaction_effect_bps v1.0. Sums exact values, rounds after summing.',
    attr.total_contribution_bps AS ROUND(SUM(total_bps), 1)
      WITH SYNONYMS = ('contribution to active return', 'total effect')
      COMMENT = 'Sum of the three effects; reconciles to active return.',

    -- Allocation
    alloc.market_value_cad  AS SUM(market_value_cad)
      WITH SYNONYMS = ('market value', 'assets', 'AUM')
      COMMENT = 'market_value v1.0, CAD, at quarter end.',
    alloc.actual_weight_pct AS SUM(actual_weight_pct)
      WITH SYNONYMS = ('weight', 'actual weight')
      COMMENT = 'asset_allocation v1.1: share of fund market value, percent.',
    alloc.policy_weight_pct AS SUM(policy_weight_pct)
      WITH SYNONYMS = ('policy weight', 'target weight')
      COMMENT = 'Board-approved policy weight, percent.',
    alloc.active_weight_pct AS SUM(active_weight_pct)
      WITH SYNONYMS = ('overweight', 'underweight', 'active weight')
      COMMENT = 'Actual minus policy weight, percentage points.'
  )

  COMMENT = 'Total fund reporting: approved figures only (REPORTING layer). Owner: Investment Reporting.';

-- ---------------------------------------------------------------------
-- 3. LOOK AT WHAT YOU DEFINED
-- ---------------------------------------------------------------------
SHOW SEMANTIC METRICS    IN SEMANTIC VIEW SV_TOTAL_FUND;
SHOW SEMANTIC DIMENSIONS IN SEMANTIC VIEW SV_TOTAL_FUND;

-- ---------------------------------------------------------------------
-- 4. QUERY IT: you name metrics and dimensions; Snowflake writes the joins
-- ---------------------------------------------------------------------
-- 4a. Headline (expect Q3 2026 | 1.6765 | 1.7447 | -6.8)
SELECT * FROM SEMANTIC_VIEW(
  SV_TOTAL_FUND
  DIMENSIONS perf.quarter
  METRICS perf.fund_return_pct, perf.benchmark_return_pct, perf.active_return_bps
);

-- 4b. Fund-level attribution (expect -9.4 | +3.8 | -1.2 | -6.8)
SELECT * FROM SEMANTIC_VIEW(
  SV_TOTAL_FUND
  DIMENSIONS perf.quarter
  METRICS attr.allocation_effect_bps, attr.selection_effect_bps,
          attr.interaction_effect_bps, attr.total_contribution_bps
);

-- 4c. Attribution by sleeve (expect CE +7.6, FI -6.7, GE -7.7 in total_contribution_bps)
SELECT * FROM SEMANTIC_VIEW(
  SV_TOTAL_FUND
  DIMENSIONS perf.quarter, attr.sleeve
  METRICS attr.allocation_effect_bps, attr.selection_effect_bps,
          attr.interaction_effect_bps, attr.total_contribution_bps
)
ORDER BY sleeve;

-- 4d. Asset mix against policy (expect Fixed Income 31.4% vs 35.0%)
SELECT * FROM SEMANTIC_VIEW(
  SV_TOTAL_FUND
  DIMENSIONS perf.quarter, alloc.sleeve
  METRICS alloc.market_value_cad, alloc.actual_weight_pct,
          alloc.policy_weight_pct, alloc.active_weight_pct
)
ORDER BY sleeve;

-- ---------------------------------------------------------------------
-- 5. RECONCILE: the semantic view must agree with the published views
--    (expect 0 rows = no differences)
-- ---------------------------------------------------------------------
WITH sv AS (
  SELECT * FROM SEMANTIC_VIEW(
    SV_TOTAL_FUND
    DIMENSIONS perf.quarter
    METRICS attr.allocation_effect_bps, attr.selection_effect_bps, attr.interaction_effect_bps
  )
),
pub AS (
  SELECT quarter_label,
         ROUND(MAX(IFF(effect = 'Allocation',  effect_bps, NULL)), 1) AS allocation_bps,
         ROUND(MAX(IFF(effect = 'Selection',   effect_bps, NULL)), 1) AS selection_bps,
         ROUND(MAX(IFF(effect = 'Interaction', effect_bps, NULL)), 1) AS interaction_bps
  FROM PENSION_DB.REPORTING.V_ATTRIBUTION_SUMMARY
  GROUP BY quarter_label
)
SELECT sv.quarter, sv.allocation_effect_bps, pub.allocation_bps,
       sv.selection_effect_bps, pub.selection_bps,
       sv.interaction_effect_bps, pub.interaction_bps
FROM sv JOIN pub ON pub.quarter_label = sv.quarter
WHERE sv.allocation_effect_bps  <> pub.allocation_bps
   OR sv.selection_effect_bps   <> pub.selection_bps
   OR sv.interaction_effect_bps <> pub.interaction_bps;

-- ---------------------------------------------------------------------
-- 6. SHARE IT: readers (Power BI and the assistant inherit this role)
--    need SELECT on the semantic view only, not on the views beneath it
-- ---------------------------------------------------------------------
GRANT SELECT ON SEMANTIC VIEW PENSION_DB.REPORTING.SV_TOTAL_FUND TO ROLE PENSION_REPORT_READER;

-- Test as the reader, with nothing borrowed from other roles
USE ROLE PENSION_REPORT_READER;
USE SECONDARY ROLES NONE;
SELECT * FROM SEMANTIC_VIEW(
  PENSION_DB.REPORTING.SV_TOTAL_FUND
  DIMENSIONS perf.quarter
  METRICS perf.active_return_bps, attr.total_contribution_bps
);   -- expect Q3 2026 | -6.8 | -6.8

USE ROLE PENSION_ENGINEER;
USE SECONDARY ROLES ALL;
