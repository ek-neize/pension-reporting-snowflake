"""
Turning a question into a validated request.

The language model proposes a parse; Python decides. Quarters are resolved
by code against the approved snapshots, never guessed by the model, and a
keyword guardrail catches unsupported breakdowns even if the model misses them.
"""
from __future__ import annotations

import json
import re

from .catalog import INTENTS, METRICS, SLEEVES

# ---------------------------------------------------------------------------
# Keyword rules (also used as a fallback when the model's output is unusable)
# ---------------------------------------------------------------------------
UNSUPPORTED_BREAKDOWNS = {
    "strategy": r"\bstrateg(y|ies|ic)\b",
    "manager": r"\bmanagers?\b|\bportfolio managers?\b",
    "region or country": r"\bregions?\b|\bcountr(y|ies)\b|\bgeograph",
    "sector or industry": r"\bsectors?\b|\bindustr(y|ies)\b",
    "security or holding": r"\bsecurit(y|ies)\b|\bholdings?\b|\bstocks?\b|\bpositions?\b",
    "currency": r"\bcurrenc(y|ies)\b|\bfx\b",
    "private or alternative assets": r"\bprivate\b|\breal estate\b|\binfrastructure\b|\bhedge funds?\b",
    "daily or monthly period": r"\bdaily\b|\bmonthly\b|\bby month\b|\beach month\b",
    "annual or year-to-date period": r"\bytd\b|\byear[- ]to[- ]date\b|\bannual(ised|ized)?\b|\bsince inception\b|\bone[- ]year\b",
}
FORECAST = r"\bforecast\b|\bpredict\b|\bnext quarter\b|\bwill (the fund|we)\b|\bexpect(ed)? (return|performance)\b"

SLEEVE_PATTERNS = {
    "CE": r"canadian equit|cdn equit|\btsx\b|canadian stocks",
    "GE": r"global equit|international equit|\bmsci\b|foreign equit",
    "FI": r"fixed income|\bbonds?\b|universe bond",
}

QUARTER_PATTERNS = [
    r"\bq[1-4]\s*(?:fy)?\s*\d{4}\b",
    r"\b(?:first|second|third|fourth)\s+quarter(?:\s+(?:of\s+)?\d{4})?\b",
    r"\bq[1-4]\b",
    r"\bquarter end(?:ed|ing)?\s+(?:on\s+)?\w+\s*\d{0,2},?\s*\d{0,4}",
    r"\b(?:this|last|latest|current|previous|prior|most recent|recent)\s+quarter\b",
    r"\b(?:january|february|march|april|may|june|july|august|september|october|november|december)\b(?:\s+\d{1,2},?)?(?:\s+\d{4})?",
    r"\b(?:19|20)\d{2}\b",
    r"\blatest\b|\bmost recent\b",
]


def _find_quarter_text(q: str) -> str | None:
    for pat in QUARTER_PATTERNS:
        m = re.search(pat, q, re.I)
        if m:
            return m.group(0).strip()
    return None


def rule_parse(question: str) -> dict:
    q = question.lower()
    sleeve = next((code for code, pat in SLEEVE_PATTERNS.items() if re.search(pat, q)), None)
    breakdown = next((name for name, pat in UNSUPPORTED_BREAKDOWNS.items() if re.search(pat, q)), None)
    if sleeve and not breakdown:
        breakdown = "sleeve"

    if re.search(FORECAST, q):
        intent = "out_of_scope"
    elif re.search(r"\bwhat (is|are|does)\b.*\b(mean|definition|defined)\b|\bmade (up )?of\b|\bcompos(ed|ition)\b|\bconsists? of\b|\bwhat goes into\b|\bdefin|\bhow (is|are|do you|was) .*(calculat|measur|defin)|\bmethodolog|\bexplain (the )?(term|metric)", q):
        intent = "definition"
    elif re.search(r"\bdr(o|i)ve|\bdriver|\bwhy\b|\battribut|\ballocation effect|\bselection|\binteraction|\bcontribut|\bexplain the (difference|gap|result)", q):
        intent = "drivers"
    elif re.search(r"\basset mix|\bweights?\b|\boverweight|\bunderweight|\bmarket value|\ballocation\b|\bhow much .* (in|hold)|\bpolicy (mix|weight)", q):
        intent = "allocation"
    elif re.search(r"\bclose\b|\bsnapshot|\bapproved\b|\bas of\b|\breporting date|\bpublished\b|\bchecks?\b", q):
        intent = "status"
    elif re.search(r"\breturn|\bperform|\bbenchmark|\bactive\b|\bbeat\b|\btrail|\boutperform|\bunderperform|\bhow did\b", q):
        intent = "performance"
    else:
        intent = "out_of_scope"

    metrics = []
    if intent == "performance":
        metrics = ["quarterly_twr", "benchmark_return", "active_return_bps"]
    elif intent == "drivers":
        metrics = ["allocation_effect_bps", "selection_effect_bps", "interaction_effect_bps"]
    elif intent == "allocation":
        metrics = ["asset_allocation", "market_value"]
    elif intent == "definition":
        for mid, spec in METRICS.items():
            words = mid.replace("_bps", "").replace("_", " ")
            if words in q or spec["label"].lower() in q:
                metrics.append(mid)
        if not metrics:
            if "time-weighted" in q or "twr" in q or "time weighted" in q:
                metrics = ["quarterly_twr"]
            elif "benchmark" in q:
                metrics = ["benchmark_return"]
            elif "active" in q:
                metrics = ["active_return_bps"]
            elif "allocation" in q:
                metrics = ["allocation_effect_bps", "asset_allocation"]
            elif "selection" in q:
                metrics = ["selection_effect_bps"]

    return {
        "intent": intent,
        "metrics": metrics,
        "quarter_text": _find_quarter_text(question),
        "sleeve": sleeve,
        "requested_breakdown": breakdown,
    }


# ---------------------------------------------------------------------------
# Model output -> validated parse
# ---------------------------------------------------------------------------
def extract_json(text: str) -> dict | None:
    m = re.search(r"\{.*\}", text or "", re.S)
    if not m:
        return None
    try:
        return json.loads(m.group(0))
    except json.JSONDecodeError:
        return None


_SLEEVE_WORDS = r"\b(asset[- ]class(es)?|sleeves?|asset class level|by asset class)\b"
_NO_BREAKDOWN = {"none", "null", "n/a", "fund", "total", "total fund", "policy", "benchmark",
                 "policy weight", "versus policy", "quarter", "quarterly"}


def normalise_breakdown(value) -> str | None:
    """
    Map the model's free-text breakdown onto the fixed vocabulary the graph checks:
    None (total fund), 'sleeve', or one of the UNSUPPORTED_BREAKDOWNS names.
    Anything unrecognised is dropped; the rule-based scan still catches real ones.
    """
    if not value or not isinstance(value, str):
        return None
    v = value.lower().strip()
    if v in _NO_BREAKDOWN:
        return None
    if re.search(_SLEEVE_WORDS, v) or any(re.search(pat, v) for pat in SLEEVE_PATTERNS.values()):
        return "sleeve"
    for name, pat in UNSUPPORTED_BREAKDOWNS.items():
        if v == name or re.search(pat, v):
            return name
    return None


def validate_parse(candidate: dict | None, question: str) -> tuple[dict, str]:
    """Return a safe parse and where it came from ('model', 'model+guardrail' or 'rules')."""
    rules = rule_parse(question)
    if not isinstance(candidate, dict) or candidate.get("intent") not in INTENTS:
        return rules, "rules"

    metrics = [m for m in candidate.get("metrics") or [] if m in METRICS]
    sleeve = candidate.get("sleeve") if candidate.get("sleeve") in SLEEVES else None
    parse = {
        "intent": candidate["intent"],
        "metrics": metrics,
        "quarter_text": candidate.get("quarter_text") or None,
        "sleeve": sleeve,
        "requested_breakdown": normalise_breakdown(candidate.get("requested_breakdown")),
    }
    source = "model"
    # "Canadian" and "Global" Equities sound geographic, but they are asset-class sleeves.
    # If a sleeve is named and the rules found no other breakdown, a model "region" is wrong.
    if (parse["requested_breakdown"] == "region or country" and rules["sleeve"]
            and rules["requested_breakdown"] in (None, "sleeve")):
        parse["requested_breakdown"] = "sleeve"
        source = "model+guardrail"
    # A question about effects or weights is never a plain 'performance' question;
    # mislabelling it would wrongly refuse sleeve-level attribution or allocation.
    if parse["intent"] == "performance" and rules["intent"] in ("drivers", "allocation"):
        parse["intent"] = rules["intent"]
        parse["metrics"] = parse["metrics"] or rules["metrics"]
        source = "model+guardrail"
    # Deterministic guardrails override the model where it matters
    if rules["requested_breakdown"] and rules["requested_breakdown"] != "sleeve":
        if parse["requested_breakdown"] != rules["requested_breakdown"]:
            parse["requested_breakdown"] = rules["requested_breakdown"]
            source = "model+guardrail"
    if rules["intent"] == "out_of_scope" and re.search(FORECAST, question.lower()):
        parse["intent"] = "out_of_scope"
        source = "model+guardrail"
    if not parse["quarter_text"] and rules["quarter_text"]:
        parse["quarter_text"] = rules["quarter_text"]
        source = "model+guardrail"
    if not parse["sleeve"] and rules["sleeve"]:
        parse["sleeve"] = rules["sleeve"]
    return parse, source


# ---------------------------------------------------------------------------
# Quarter resolution: code, not the model, decides which snapshot to read
# ---------------------------------------------------------------------------
_MONTH_Q = {"january": 1, "february": 1, "march": 1, "april": 2, "may": 2, "june": 2,
            "july": 3, "august": 3, "september": 3, "october": 4, "november": 4, "december": 4}
_ORDINAL_Q = {"first": 1, "second": 2, "third": 3, "fourth": 4}


def resolve_quarter(quarter_text: str | None, available: list[str], latest: str | None
                    ) -> tuple[str | None, str | None, str | None]:
    """
    Returns (quarter_label, note, error).
    note  = how an ambiguous phrase was interpreted (shown to the user)
    error = why no approved quarter matches (the request is refused)
    """
    listed = ", ".join(available) if available else "none"
    if not latest:
        return None, None, "No quarter has an approved snapshot yet."
    if not quarter_text:
        return latest, f"No period was given, so this uses the latest approved quarter, {latest}.", None

    t = quarter_text.lower().strip()
    latest_year = int(latest.split()[-1])

    if re.search(r"\b(this|current|last|latest|previous|prior|most recent|recent)\s+quarter\b|\blatest\b|\bmost recent\b", t):
        return latest, f"Interpreting \"{quarter_text}\" as the latest approved quarter, {latest}.", None

    m = re.search(r"\bq([1-4])\s*(?:fy)?\s*(\d{4})\b", t)
    if m:
        label = f"Q{m.group(1)} {m.group(2)}"
        if label in available:
            return label, None, None
        return None, None, f"{label} has no approved snapshot. Approved quarters: {listed}."

    m = re.search(r"\b(first|second|third|fourth)\s+quarter(?:\s+(?:of\s+)?(\d{4}))?", t)
    if m:
        year = int(m.group(2)) if m.group(2) else latest_year
        label = f"Q{_ORDINAL_Q[m.group(1)]} {year}"
        if label in available:
            note = None if m.group(2) else f"Assuming {label}, the latest year with that quarter approved."
            return label, note, None
        return None, None, f"{label} has no approved snapshot. Approved quarters: {listed}."

    m = re.search(r"\bq([1-4])\b", t)
    if m:
        matches = [a for a in available if a.startswith(f"Q{m.group(1)} ")]
        if matches:
            return matches[-1], f"Assuming {matches[-1]}, the most recent approved Q{m.group(1)}.", None
        return None, None, f"No approved snapshot exists for Q{m.group(1)}. Approved quarters: {listed}."

    m = re.search(r"\b(january|february|march|april|may|june|july|august|september|october|november|december)\b", t)
    if m:
        y = re.search(r"\b(19|20)\d{2}\b", t)
        year = int(y.group(0)) if y else latest_year
        label = f"Q{_MONTH_Q[m.group(1)]} {year}"
        if "quarter" not in t and not re.search(r"\b(30|31)\b", t):
            return None, None, ("Monthly figures are not published; reporting is quarterly. "
                                f"{label} is the quarter containing {m.group(1).title()}." if label in available
                                else f"Monthly figures are not published. Approved quarters: {listed}.")
        if label in available:
            return label, f"Interpreting \"{quarter_text}\" as {label}.", None
        return None, None, f"{label} has no approved snapshot. Approved quarters: {listed}."

    y = re.search(r"\b(19|20)\d{2}\b", t)
    if y:
        return None, None, ("Annual and calendar-year figures are not published; reporting is quarterly. "
                            f"Approved quarters: {listed}.")

    return None, None, f"Couldn't match \"{quarter_text}\" to a quarter. Approved quarters: {listed}."
