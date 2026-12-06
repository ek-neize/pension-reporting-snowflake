# Total Fund Reporting & AI Analyst

![Executive page](powerbi/executive_page.png)

Quarterly investment reporting for a simulated Canadian pension fund,
with a governed metric layer shared by Power BI and a LangGraph assistant.

**Stack:** Snowflake · dbt · Power BI · Python · LangGraph · Snowflake Cortex

## Q3 2026 results

| Metric | Value |
|---|---|
| Fund return (TWR) | 1.68% |
| Policy benchmark return | 1.74% |
| Active return | -6.8 bps |
| Allocation / Selection / Interaction | -9.4 / +3.8 / -1.2 bps |

## Progress
- [x] Lesson 1: Snowflake account setup: roles, warehouse, resource monitor (`sql/01_setup.sql`)
- [x] Lesson 2: Return methodology and hand-calculated answer key (`docs/methodology.md`)
- [x] Lesson 3: Synthetic data and raw load with `COPY INTO` (`scripts/generate_data.py`, `sql/02_raw_load.sql`)
- [x] Lesson 4: dbt models, close controls and tests (`dbt/`, 38 passing)
- [x] Lesson 5: Governance: metric catalog, quarter-close procedure, approved snapshots (`sql/03_governance.sql`, `sql/04_attribution_publishing.sql`)
- [x] Lesson 6: Power BI executive report on approved views (`powerbi/`)
- [x] Lesson 7: Governed AI assistant on Snowflake Cortex (`assistant/`, `sql/05_assistant_access.sql`)
- [ ] Lesson 8: Semantic view, demo and board brief

## AI reporting assistant (Lesson 7)

A LangGraph assistant that answers executive questions from **approved, published figures only**.

- **Model:** Snowflake Cortex `AI_COMPLETE` (claude-haiku-4-5), called inside Snowflake, so the data never leaves the account.
- **Access:** service user `PENSION_AI_SVC` (key-pair auth) with role `PENSION_ASSISTANT`: read-only on `REPORTING` views plus `CORTEX_USER`; no access to `ANALYTICS` or `RAW`.
- **Governance:** the model only classifies the question and rewrites a draft. Code picks the quarter, runs fixed read-only SQL, builds the draft, verifies every number (value, sign and direction) and adds the snapshot and metric-version citation. Anything off-menu (strategy, manager, region, security, monthly, forecasts) is refused with a list of what *is* available.
- **Evaluation:** 30 questions across accuracy, drivers, citations, ambiguous dates and out-of-scope requests.
  Live result: **30/30** (`assistant/evals/results.md`). The first live run scored 23/30; the fixes added breakdown normalisation, an intent guardrail and a sign/direction verifier, each covered by a unit test (11 tests).
- **Run it:** `cd assistant && source .env && python -m pension_assistant.cli "How did the fund do this quarter?"`

## Repository map

| Path | Contents |
|---|---|
| `sql/` | Setup, raw load, governance, publishing and assistant access scripts |
| `scripts/` | Synthetic data generator |
| `dbt/` | Staging, fact and mart models; close controls; tests |
| `docs/` | Methodology and answer key |
| `powerbi/` | Executive report (.pbix, PDF, screenshot) |
| `assistant/` | LangGraph assistant, tests and evaluation |

Secrets are never committed: private keys (`.p8`), `profiles.yml` and `assistant/.env` stay local.
