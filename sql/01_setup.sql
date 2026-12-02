-- =====================================================================
-- 01_setup.sql
-- Total Fund Reporting & AI Analyst: Snowflake account setup
-- Creates roles, warehouse, database, schemas, grants and a cost guardrail.
-- Idempotent: safe to rerun. Run top to bottom (Ctrl+A, then Ctrl+Enter).
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. ROLES: engineer builds everything; reader sees approved data only
-- ---------------------------------------------------------------------
USE ROLE SECURITYADMIN;

CREATE ROLE IF NOT EXISTS PENSION_ENGINEER
  COMMENT = 'Builds and maintains the pension reporting platform';

CREATE ROLE IF NOT EXISTS PENSION_REPORT_READER
  COMMENT = 'Read-only access to approved REPORTING views';

-- Role hierarchy: SYSADMIN > PENSION_ENGINEER > PENSION_REPORT_READER
GRANT ROLE PENSION_REPORT_READER TO ROLE PENSION_ENGINEER;
GRANT ROLE PENSION_ENGINEER      TO ROLE SYSADMIN;

-- Replace with the exact result of SELECT CURRENT_USER();
-- Double quotes are required if the name contains a dot, and make it case-sensitive.
GRANT ROLE PENSION_ENGINEER TO USER "<YOUR_SNOWFLAKE_USER>";


-- ---------------------------------------------------------------------
-- 2. WAREHOUSE: smallest size, suspends after 60 idle seconds
-- ---------------------------------------------------------------------
USE ROLE SYSADMIN;

CREATE WAREHOUSE IF NOT EXISTS PENSION_WH
  WAREHOUSE_SIZE      = 'XSMALL'
  AUTO_SUSPEND        = 60
  AUTO_RESUME         = TRUE
  INITIALLY_SUSPENDED = TRUE;

GRANT USAGE ON WAREHOUSE PENSION_WH TO ROLE PENSION_ENGINEER;
GRANT USAGE ON WAREHOUSE PENSION_WH TO ROLE PENSION_REPORT_READER;


-- ---------------------------------------------------------------------
-- 3. DATABASE AND FOUR LAYERS
-- ---------------------------------------------------------------------
USE ROLE SYSADMIN;

CREATE DATABASE IF NOT EXISTS PENSION_DB
  COMMENT = 'Simulated Canadian pension fund - total fund reporting';

CREATE SCHEMA IF NOT EXISTS PENSION_DB.RAW        COMMENT = 'Landing zone: data exactly as received';
CREATE SCHEMA IF NOT EXISTS PENSION_DB.ANALYTICS  COMMENT = 'Cleaned, modeled data and metric calculations';
CREATE SCHEMA IF NOT EXISTS PENSION_DB.REPORTING  COMMENT = 'Approved, published views for Power BI and AI';
CREATE SCHEMA IF NOT EXISTS PENSION_DB.GOVERNANCE COMMENT = 'Metric catalog, close-check results, snapshot log';

GRANT USAGE ON DATABASE PENSION_DB TO ROLE PENSION_ENGINEER;
GRANT ALL ON ALL SCHEMAS IN DATABASE PENSION_DB TO ROLE PENSION_ENGINEER;


-- ---------------------------------------------------------------------
-- 4. READER ACCESS: REPORTING schema only (least privilege)
-- ---------------------------------------------------------------------
USE ROLE SECURITYADMIN;

GRANT USAGE ON DATABASE PENSION_DB           TO ROLE PENSION_REPORT_READER;
GRANT USAGE ON SCHEMA   PENSION_DB.REPORTING TO ROLE PENSION_REPORT_READER;

-- Future grants: views created in REPORTING later are readable automatically
GRANT SELECT ON FUTURE VIEWS IN SCHEMA PENSION_DB.REPORTING TO ROLE PENSION_REPORT_READER;


-- ---------------------------------------------------------------------
-- 5. COST GUARDRAIL: notify at 75%, suspend at 100% of 25 credits
-- ---------------------------------------------------------------------
USE ROLE ACCOUNTADMIN;

CREATE RESOURCE MONITOR IF NOT EXISTS PENSION_RM
  WITH CREDIT_QUOTA = 25
  TRIGGERS ON 75 PERCENT DO NOTIFY
           ON 100 PERCENT DO SUSPEND;

ALTER WAREHOUSE PENSION_WH SET RESOURCE_MONITOR = PENSION_RM;


-- ---------------------------------------------------------------------
-- 6. SMOKE TEST: expect a 25 / 40 / 35% asset mix
-- ---------------------------------------------------------------------
USE ROLE PENSION_ENGINEER;
USE WAREHOUSE PENSION_WH;
USE SCHEMA PENSION_DB.RAW;

CREATE OR REPLACE TABLE HELLO_FUND (
    asset_class  STRING,
    market_value NUMBER(18,2),
    currency     STRING
);

INSERT INTO HELLO_FUND VALUES
    ('Canadian Equities', 25000000.00, 'CAD'),
    ('Global Equities',   40000000.00, 'CAD'),
    ('Fixed Income',      35000000.00, 'CAD');

SELECT asset_class,
       market_value,
       ROUND(market_value / SUM(market_value) OVER () * 100, 1) AS weight_pct
FROM HELLO_FUND;
