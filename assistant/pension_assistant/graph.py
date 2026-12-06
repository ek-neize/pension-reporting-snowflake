"""
The assistant as a LangGraph state machine.

    understand -> resolve -+-> refuse ---------------------------------> END
                           +-> fetch -> retrieve -> draft -> write -> verify -> finalize -> END

Only two nodes call the language model (understand, write). Every other step
is deterministic Python: which quarter, which approved query, the draft
answer, the number check and the citation.
"""
from __future__ import annotations

import re
from typing import Any, TypedDict

from langgraph.graph import END, START, StateGraph

from . import prompts
from .catalog import METRICS, SLEEVES, SUPPORTED_SUMMARY
from .formatting import bps, cad, pct
from .parsing import extract_json, resolve_quarter, validate_parse
from .retrieval import retrieve


class State(TypedDict, total=False):
    question: str
    parse: dict
    parse_source: str
    quarter: str | None
    note: str | None
    refusal: str | None
    snapshot: dict | None
    facts: list[dict]
    definitions_used: list[dict]
    draft: str
    answer: str
    verified: bool
    fallback_used: bool
    citation: str
    final: str


# Breakdowns the assistant can serve; anything else is refused
_ALLOWED_BREAKDOWNS = {None, "", "fund", "total", "total fund", "sleeve", "asset class", "asset-class sleeve"}
_PERIOD_MESSAGES = {
    "daily or monthly period": "Daily and monthly figures are not published; reporting is quarterly.",
    "annual or year-to-date period": ("Annual and year-to-date figures are not published; "
                                      "reporting is quarterly."),
}
_SIGNED = re.compile(r"[+-]\d[\d,]*(?:\.\d+)?\s(?:bps|points)")
_POSITIVE_WORDS = re.compile(r"\b(outperform\w*|beat|beats|ahead of)\b")
_NEGATIVE_WORDS = re.compile(r"\b(underperform\w*|trail\w*|lagg\w*|fell short|behind)\b")
_NEGATED = re.compile(r"\b(did not|didn't|does not|doesn't|failed to|not)\s+(beat|outperform\w*)\b")


def build_graph(store, llm, methodology_docs: list[dict] | None = None):
    methodology_docs = methodology_docs or []

    # ------------------------------------------------------------------ nodes
    def understand(state: State) -> State:
        raw = llm.complete(prompts.parse_prompt(state["question"]))
        parse, source = validate_parse(extract_json(raw), state["question"])
        return {"parse": parse, "parse_source": source}

    def resolve(state: State) -> State:
        p = state["parse"]
        context = store.context()
        available = [r["quarter_label"] for r in store.quarters()]
        latest = context["quarter_label"] if context else None
        out: State = {"snapshot": context, "refusal": None, "note": None, "quarter": None}

        if p["intent"] == "out_of_scope":
            out["refusal"] = ("I can only report approved, published results; I can't forecast, advise "
                              "or answer questions outside fund reporting.")
            return out

        breakdown = (p.get("requested_breakdown") or "").lower().strip() or None
        if breakdown not in _ALLOWED_BREAKDOWNS:
            out["refusal"] = _PERIOD_MESSAGES.get(
                breakdown, f"A breakdown by {breakdown} isn't part of the approved reporting.")
            return out

        if p["intent"] == "performance" and p.get("sleeve"):
            out["refusal"] = (f"Returns for individual sleeves such as {SLEEVES[p['sleeve']]} aren't "
                              "published; fund, benchmark and active return are reported for the total "
                              f"fund only. For {SLEEVES[p['sleeve']]}, I can give its attribution "
                              "effects and its weight against policy.")
            return out

        if p["intent"] in ("definition", "status") and not p.get("quarter_text"):
            out["quarter"] = latest
            return out

        quarter, note, error = resolve_quarter(p.get("quarter_text"), available, latest)
        if error:
            out["refusal"] = error
            return out
        out["quarter"], out["note"] = quarter, note
        return out

    def refuse(state: State) -> State:
        snap = state.get("snapshot")
        msg = f"{state['refusal']}\n\n{SUPPORTED_SUMMARY}"
        cite = (f"Latest approved snapshot: {snap['snapshot_id']} ({snap['quarter_label']}, reporting date "
                f"{_date(snap['reporting_date'])})." if snap else "")
        return {"final": msg + ("\n\n" + cite if cite else ""), "facts": [], "verified": True,
                "fallback_used": False, "citation": cite, "answer": msg}

    def fetch(state: State) -> State:
        p, q = state["parse"], state["quarter"]
        facts: list[dict] = []

        def add(key, label, value):
            facts.append({"key": key, "label": label, "value": value})

        if p["intent"] in ("performance", "drivers"):
            perf = store.performance(q)
            if perf:
                add("quarterly_twr", "Fund return", pct(perf["fund_return_pct"], already_pct=True))
                add("benchmark_return", "Benchmark return", pct(perf["benchmark_return_pct"], already_pct=True))
                add("active_return_bps", "Active return", bps(perf["active_return_bps"]))
                state["snapshot"] = {**(state.get("snapshot") or {}), "snapshot_id": perf["snapshot_id"],
                                     "quarter_label": q, "reporting_date": perf["period_end_date"]}

        if p["intent"] == "drivers":
            rows = store.attribution(q)
            if p.get("sleeve"):
                rows = [r for r in rows if r["sleeve_code"] == p["sleeve"]]
            totals = {e: sum(r[f"{e}_bps"] for r in rows) for e in ("allocation", "selection", "interaction")}
            scope = SLEEVES[p["sleeve"]] if p.get("sleeve") else "Fund"
            for e, v in totals.items():
                add(f"{e}_effect_bps", f"{scope} {e} effect", bps(v))
            if rows and not p.get("sleeve"):
                largest = max(totals, key=lambda e: abs(totals[e]))
                lead = max(rows, key=lambda r: abs(r[f"{largest}_bps"]))
                add("largest_effect", "Largest effect", f"{largest} ({bps(totals[largest])})")
                add("largest_effect_lead", f"Largest {largest} contributor",
                    f"{lead['sleeve_name']} ({bps(lead[f'{largest}_bps'])})")
                for r in rows:
                    add("sleeve_total", f"{r['sleeve_name']} total contribution", bps(r["total_bps"]))

        if p["intent"] == "allocation":
            rows = store.allocation(q)
            if p.get("sleeve"):
                rows = [r for r in rows if r["sleeve_code"] == p["sleeve"]]
            for r in rows:
                add("asset_allocation", f"{r['sleeve_name']} weight",
                    f"{r['actual_weight_pct']:.1f}% vs policy {r['policy_weight_pct']:.1f}% "
                    f"({r['active_weight_pct']:+.1f} points)")
                add("market_value", f"{r['sleeve_name']} market value", cad(r["market_value_cad"]))
            if rows:
                add("as_of", "As of", _date(rows[0]["as_of_date"]))

        if p["intent"] == "status":
            snap = state.get("snapshot")
            if snap:
                add("snapshot", "Latest approved snapshot", snap["snapshot_id"])
                add("snapshot_quarter", "Quarter", snap["quarter_label"])
                add("reporting_date", "Reporting date", _date(snap["reporting_date"]))
            for s in store.status():
                if s["quarter_label"] == q:
                    add("close_status", f"Latest close attempt for {q}",
                        f"{s['status']}, {s['checks_run'] - s['checks_failed']} of {s['checks_run']} checks passed")

        if not facts and p["intent"] != "definition":
            return {"facts": [], "refusal": f"No approved figures were found for {q}."}
        return {"facts": facts, "snapshot": state.get("snapshot")}

    def retrieve_defs(state: State) -> State:
        p = state["parse"]
        metric_ids = p["metrics"] or {
            "performance": ["quarterly_twr", "benchmark_return", "active_return_bps"],
            "drivers": ["allocation_effect_bps", "selection_effect_bps", "interaction_effect_bps"],
            "allocation": ["asset_allocation"],
        }.get(p["intent"], [])
        docs = retrieve(state["question"], metric_ids, store.definitions(), methodology_docs,
                        k=4 if p["intent"] == "drivers" else 3)
        return {"definitions_used": docs}

    def draft(state: State) -> State:
        return {"draft": _draft(state)}

    def write(state: State) -> State:
        facts_text = "\n".join(f"- {f['label']}: {f['value']}" for f in state["facts"]) or "- (none)"
        defs_text = "\n".join(f"- [{d['source']}] {d['text']}" for d in state["definitions_used"]) or "- (none)"
        raw = llm.complete(prompts.write_prompt(state["question"], facts_text, defs_text,
                                                state.get("note"), state["draft"]))
        return {"answer": (raw or "").strip()}

    def verify(state: State) -> State:
        allowed = _numbers(" ".join(f["value"] + " " + f["label"] for f in state["facts"]))
        allowed |= _numbers(" ".join(d["text"] + " " + d["source"] for d in state["definitions_used"]))
        allowed |= _numbers(f"{state.get('quarter') or ''} {state.get('note') or ''} 10,000 100")
        answer = (state.get("answer", "") or "").replace("\u2212", "-")  # Unicode minus -> hyphen
        unknown = _numbers(answer) - allowed
        # every figure the draft states must survive the rewrite
        required = _numbers(" ".join(f["value"] for f in state["facts"])) & _numbers(state["draft"])
        missing = required - _numbers(answer)
        # signed figures (bps, weight points) must keep their sign: "-9.4 bps", not "9.4 bps"
        lost_sign = [x for x in _SIGNED.findall(state["draft"]) if x not in answer]
        ok = bool(answer) and not unknown and not missing and not lost_sign and _direction_ok(state, answer)
        return {"verified": ok, "fallback_used": not ok, "answer": answer if ok else state["draft"]}

    def finalize(state: State) -> State:
        snap = state.get("snapshot") or {}
        catalog = {d["metric_id"]: d["version"] for d in store.definitions()}
        reported = {f["key"] for f in state["facts"] if f["key"] in METRICS}
        reported |= {d["metric_id"] for d in state["definitions_used"]
                     if d.get("metric_id") in (state["parse"].get("metrics") or [])}
        versions = sorted(f"{m} v{catalog[m]}" for m in reported if m in catalog)
        method = sorted({d["source"] for d in state["definitions_used"] if not d.get("metric_id")})
        parts = []
        if snap.get("snapshot_id"):
            parts.append(f"Snapshot {snap['snapshot_id']} ({snap.get('quarter_label')}, reporting date "
                         f"{_date(snap.get('reporting_date'))})")
        if versions:
            parts.append("definitions " + ", ".join(versions))
        if method:
            parts.append("; ".join(method))
        citation = "Source: " + "; ".join(parts) + "." if parts else ""
        return {"citation": citation, "final": state["answer"] + ("\n\n" + citation if citation else "")}

    # ------------------------------------------------------------------ wiring
    g = StateGraph(State)
    for name, fn in [("understand", understand), ("resolve", resolve), ("refuse", refuse),
                     ("fetch", fetch), ("retrieve", retrieve_defs), ("draft", draft),
                     ("write", write), ("verify", verify), ("finalize", finalize)]:
        g.add_node(name, fn)
    g.add_edge(START, "understand")
    g.add_edge("understand", "resolve")
    g.add_conditional_edges("resolve", lambda s: "refuse" if s.get("refusal") else "fetch",
                            {"refuse": "refuse", "fetch": "fetch"})
    g.add_conditional_edges("fetch", lambda s: "refuse" if s.get("refusal") else "retrieve",
                            {"refuse": "refuse", "retrieve": "retrieve"})
    g.add_edge("refuse", END)
    g.add_edge("retrieve", "draft")
    g.add_edge("draft", "write")
    g.add_edge("write", "verify")
    g.add_edge("verify", "finalize")
    g.add_edge("finalize", END)
    return g.compile()


# ---------------------------------------------------------------------- helpers
def _date(v: Any) -> str:
    return str(v)[:10] if v is not None else ""


_NUM = re.compile(r"\d[\d,]*(?:\.\d+)?")


def _numbers(text: str) -> set[float]:
    """Every number in a text, as an absolute value (signs and units ignored)."""
    out = set()
    for m in _NUM.findall(text or ""):
        try:
            out.add(round(float(m.replace(",", "")), 6))
        except ValueError:
            pass
    return out


def _direction_ok(state: State, answer: str) -> bool:
    """The rewrite must not flip the result: no 'outperformed' when active return is negative."""
    act = _value(state.get("facts", []), "active_return_bps")
    if not act:
        return True
    text = _NEGATED.sub(" ", answer.lower())
    if act.startswith("-"):
        return not _POSITIVE_WORDS.search(text)
    return not _NEGATIVE_WORDS.search(answer.lower())


def _value(facts: list[dict], key: str, label_contains: str = "") -> str | None:
    for f in facts:
        if f["key"] == key and label_contains in f["label"]:
            return f["value"]
    return None


def _draft(state: State) -> str:
    """A correct, plain answer built only from the facts. Used as the model's
    starting point and as the fallback if the model's answer fails verification."""
    p, f, q = state["parse"], state["facts"], state.get("quarter")
    lines = []
    if state.get("note"):
        lines.append(state["note"])

    if p["intent"] in ("performance", "drivers"):
        fund, bm, act = (_value(f, "quarterly_twr"), _value(f, "benchmark_return"), _value(f, "active_return_bps"))
        direction = "trailed" if act and act.startswith("-") else "beat"
        lines.append(f"In {q}, the fund returned {fund} against a benchmark of {bm}, so it {direction} "
                     f"the benchmark, an active return of {act}.")

    if p["intent"] == "drivers":
        scope = SLEEVES[p["sleeve"]] if p.get("sleeve") else "Fund"
        a = _value(f, "allocation_effect_bps", scope)
        s = _value(f, "selection_effect_bps", scope)
        i = _value(f, "interaction_effect_bps", scope)
        if p.get("sleeve"):
            lines.append(f"For {scope}, the attribution effects were: allocation {a}, selection {s}, interaction {i}.")
        else:
            lines.append(f"By effect: allocation {a}, selection {s}, interaction {i}.")
            largest = _value(f, "largest_effect")
            lead = next((x for x in f if x["key"] == "largest_effect_lead"), None)
            if largest and lead:
                lines.append(f"The largest effect was {largest}, led by {lead['value']}.")
            sleeves = [x for x in f if x["key"] == "sleeve_total"]
            if sleeves:
                lines.append("Total contribution by sleeve: " + ", ".join(
                    f"{x['label'].replace(' total contribution', '')} {x['value']}" for x in sleeves) + ".")

    if p["intent"] == "allocation":
        as_of = _value(f, "as_of")
        weights = [x for x in f if x["key"] == "asset_allocation"]
        values = [x for x in f if x["key"] == "market_value"]
        lines.append(f"At {as_of}, the asset mix against policy was: " + "; ".join(
            f"{w['label'].replace(' weight', '')} {w['value']}" for w in weights) + ".")
        lines.append("Market values: " + "; ".join(
            f"{v['label'].replace(' market value', '')} {v['value']}" for v in values) + ".")

    if p["intent"] == "status":
        snap, date_, status = _value(f, "snapshot"), _value(f, "reporting_date"), _value(f, "close_status")
        lines.append(f"The latest approved snapshot is {snap}, for {q} with reporting date {date_}.")
        if status:
            lines.append(f"The latest close attempt for {q} was {status}.")

    if p["intent"] == "definition":
        asked = p.get("metrics") or []
        defs = ([d for d in state["definitions_used"] if d.get("metric_id") in asked]
                or [d for d in state["definitions_used"] if d.get("metric_id")]
                or state["definitions_used"])
        if defs:
            lines.extend(d["text"] for d in defs[:2])
        else:
            lines.append("I couldn't find an approved definition for that term. " + SUPPORTED_SUMMARY)

    return " ".join(lines)
