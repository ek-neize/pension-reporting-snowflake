# Pension reporting assistant

A LangGraph assistant that answers questions about the fund's published results,
using the same approved REPORTING views as the Power BI page.

```
understand -> resolve -+-> refuse -------------------------------------> END
                       +-> fetch -> retrieve -> draft -> write -> verify -> finalize -> END
```

| Step | Who does it | Job |
|---|---|---|
| understand | Cortex (AI_COMPLETE) + keyword guardrail | Turn the question into intent, metrics, period, sleeve and breakdown |
| resolve | Python | Map the period to an approved snapshot; refuse unsupported breakdowns, periods and forecasts |
| fetch | Python, read-only SQL | Run fixed, parameterised queries on REPORTING views only |
| retrieve | Python | Find the relevant approved definitions and methodology sections |
| draft | Python | Build a correct plain answer from the fetched figures |
| write | Cortex | Rewrite the draft for an executive, using only the given figures |
| verify | Python | Reject the rewrite if it adds or drops any number; fall back to the draft |
| finalize | Python | Add the snapshot ID, reporting date and metric definition versions |

The model never writes SQL, never chooses which data to read, and never produces
a figure that isn't in the published snapshot.

## Run

```bash
pip install -r requirements.txt
pytest -q                                         # offline tests
python -m pension_assistant.cli --offline "How did the fund do this quarter?"
cp .env.example .env && nano .env && source .env  # Snowflake settings
python -m pension_assistant.cli --trace "How did the fund perform against its benchmark this quarter, and what drove the difference?"
python evals/run_evals.py                         # live 30-question evaluation -> evals/results.md
```

Evaluation results: see `evals/results.md`.
