"""The only two prompts the model ever sees."""
from .catalog import INTENTS, METRICS, SLEEVES


def parse_prompt(question: str) -> str:
    return f"""TASK: PARSE
You classify questions for a pension fund reporting assistant. Return ONLY a JSON object, no other text.

Fields:
- "intent": one of {list(INTENTS)}.
    performance = fund return, benchmark or active return
    drivers     = attribution: why the fund beat or trailed the benchmark, or any allocation,
                  selection or interaction effect or contribution, for the fund or one asset class
    allocation  = asset mix, weights or market values
    definition  = what a metric means or how it is calculated
    status      = which snapshot or close is approved, or as of when
    out_of_scope = forecasts, advice, or anything else
- "metrics": list drawn only from {list(METRICS)}
- "quarter_text": the time period exactly as written in the question, or null. Do not interpret it.
- "sleeve": one of {list(SLEEVES)} if the question names an asset class, else null
- "requested_breakdown": one of "sleeve", "strategy", "manager", "region", "sector", "security",
  "currency", "monthly", "daily", "annual", or null. Use "sleeve" only when results are asked for
  across asset classes. Naming one asset class, or comparing to policy, is not a breakdown: use null.
  Canadian Equities, Global Equities and Fixed Income are asset classes, not regions.

QUESTION: {question}"""


def write_prompt(question: str, facts_text: str, definitions_text: str, note: str | None, draft: str) -> str:
    return f"""You are the reporting assistant for a Canadian pension fund's investment reporting team.
Rewrite the DRAFT into a clear answer for a senior executive.

Rules:
- Use only the numbers in FACTS, written exactly as they appear there. Do not calculate, round or add any number.
- Keep the + or - sign on every bps and points figure, e.g. "an allocation effect of -9.4 bps".
  Do not replace a sign with words such as "detracted 9.4 bps".
- Keep every fact the DRAFT states. Do not add facts, opinions, forecasts or advice.
- Plain English, 2 to 5 sentences, no headings or lists.
- Do not add a "Source" line; it is added automatically.
{('- Begin by stating this interpretation: ' + note) if note else ''}

QUESTION: {question}

FACTS:
{facts_text}

APPROVED DEFINITIONS:
{definitions_text}

DRAFT:
{draft}
END DRAFT"""
