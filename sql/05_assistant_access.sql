-- =====================================================================
-- 05_assistant_access.sql
-- Total Fund Reporting & AI Analyst: access for the AI reporting assistant
-- A dedicated role that can read approved REPORTING views and call Cortex,
-- and a key-pair service user that holds only that role.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. ROLE: reader access + permission to use Cortex AI functions
-- ---------------------------------------------------------------------
USE ROLE SECURITYADMIN;

CREATE ROLE IF NOT EXISTS PENSION_ASSISTANT
  COMMENT = 'AI reporting assistant: reads approved REPORTING views and calls Cortex';

GRANT ROLE PENSION_REPORT_READER TO ROLE PENSION_ASSISTANT;   -- REPORTING views only
GRANT ROLE PENSION_ASSISTANT     TO ROLE SYSADMIN;            -- keep the role hierarchy tidy

USE ROLE ACCOUNTADMIN;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE PENSION_ASSISTANT;


-- ---------------------------------------------------------------------
-- 2. SERVICE USER: key-pair only, one role, no background roles
-- ---------------------------------------------------------------------
USE ROLE SECURITYADMIN;

CREATE USER IF NOT EXISTS PENSION_AI_SVC
  TYPE                    = SERVICE
  DEFAULT_ROLE            = PENSION_ASSISTANT
  DEFAULT_WAREHOUSE       = PENSION_WH
  DEFAULT_SECONDARY_ROLES = ()
  RSA_PUBLIC_KEY          = '<contents of ai_rsa_key.pub, one line>'
  COMMENT                 = 'LangGraph reporting assistant';

GRANT ROLE PENSION_ASSISTANT TO USER PENSION_AI_SVC;


-- ---------------------------------------------------------------------
-- 3. CHECKS: run as the assistant's role, with no other roles active
-- ---------------------------------------------------------------------
USE ROLE PENSION_ASSISTANT;
USE SECONDARY ROLES NONE;
USE WAREHOUSE PENSION_WH;

-- Cortex works for this role (expect a short reply)
SELECT AI_COMPLETE('claude-haiku-4-5', 'Reply with the single word OK.');

-- Approved data is visible (expect Q3 2026, 1.6765, 1.7447, -6.8)
SELECT quarter_label, fund_return_pct, benchmark_return_pct, active_return_bps
FROM PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE;

-- The working layer is NOT visible (expect "does not exist or not authorized")
-- SELECT * FROM PENSION_DB.ANALYTICS.MART_QUARTERLY_PERFORMANCE;

USE ROLE PENSION_ENGINEER;
USE SECONDARY ROLES ALL;


-- ---------------------------------------------------------------------
-- 4. COST: Cortex usage by this user (data can take up to an hour to appear)
-- ---------------------------------------------------------------------
-- USE ROLE ACCOUNTADMIN;
-- SELECT DATE_TRUNC('day', h.start_time) AS day, h.model_name,
--        COUNT(DISTINCT h.query_id) AS calls, SUM(h.credits) AS credits
-- FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_AI_FUNCTIONS_USAGE_HISTORY h
-- GROUP BY 1, 2 ORDER BY 1 DESC;
