"""Offline tests: run with `pytest` from the assistant folder. No Snowflake needed."""
from pathlib import Path

import pytest

from pension_assistant.app import ask, build
from pension_assistant.parsing import resolve_quarter, validate_parse

FIXTURE = Path(__file__).parent / "fixture_q3_2026.json"


@pytest.fixture(scope="module")
def graph():
    return build(str(FIXTURE))


def test_headline_question_matches_power_bi(graph):
    out = ask(graph, "How did the fund perform against its benchmark this quarter, and what drove the difference?")
    for figure in ("1.68%", "1.74%", "6.8 bps", "-9.4 bps", "+3.8 bps", "-1.2 bps"):
        assert figure in out["final"]
    assert "SNP-Q3-2026-20261205-083403" in out["final"]


def test_unsupported_breakdown_is_refused_without_figures(graph):
    out = ask(graph, "Show me strategy-level performance for Q3 2026")
    assert "Available:" in out["final"] and "1.68%" not in out["final"]


def test_quarter_without_snapshot_is_refused():
    label, note, error = resolve_quarter("Q2 2026", ["Q3 2026"], "Q3 2026")
    assert label is None and "no approved snapshot" in error


def test_guardrail_overrides_model_that_misses_a_breakdown():
    model_parse = {"intent": "performance", "metrics": ["quarterly_twr"], "quarter_text": "Q3 2026",
                   "sleeve": None, "requested_breakdown": None}
    parse, source = validate_parse(model_parse, "What was performance by manager in Q3 2026?")
    assert parse["requested_breakdown"] == "manager" and source == "model+guardrail"


class _InventingModel:
    """A model that rewrites the answer with a number that isn't in the snapshot."""
    def complete(self, prompt):
        if "TASK: PARSE" in prompt:
            return '{"intent": "performance", "metrics": [], "quarter_text": "Q3 2026", "sleeve": null, "requested_breakdown": null}'
        return "The fund returned 2.15% in Q3 2026, comfortably ahead of plan."


def test_invented_number_is_caught_and_replaced():
    from pension_assistant.graph import build_graph
    from pension_assistant.store import FixtureStore
    g = build_graph(FixtureStore(FIXTURE), _InventingModel())
    out = g.invoke({"question": "What was the fund return in Q3 2026?"})
    assert out["fallback_used"] is True
    assert "2.15%" not in out["final"] and "1.68%" in out["final"]


def test_cortex_json_encoded_output_is_unwrapped():
    from pension_assistant.llm import _unwrap
    raw = '"{\\"intent\\": \\"drivers\\", \\"metrics\\": []}"'
    assert _unwrap(raw) == '{"intent": "drivers", "metrics": []}'
    assert _unwrap('"Interpreting \\"this quarter\\" as Q3"') == 'Interpreting "this quarter" as Q3'
    assert _unwrap("plain text") == "plain text"
    assert _unwrap(None) == ""


def test_model_breakdown_is_normalised():
    from pension_assistant.parsing import normalise_breakdown
    assert normalise_breakdown("Canadian equities") == "sleeve"
    assert normalise_breakdown("asset class") == "sleeve"
    assert normalise_breakdown("policy") is None
    assert normalise_breakdown("monthly") == "daily or monthly period"
    assert normalise_breakdown("by manager") == "manager"
    assert normalise_breakdown("something odd") is None


def test_effect_question_mislabelled_as_performance_is_corrected():
    model_parse = {"intent": "performance", "metrics": ["selection_effect_bps"], "quarter_text": "Q3 2026",
                   "sleeve": "CE", "requested_breakdown": "Canadian equities"}
    parse, source = validate_parse(model_parse, "What was the selection effect for Canadian equities in Q3 2026?")
    assert parse["intent"] == "drivers" and parse["requested_breakdown"] == "sleeve"
    assert source == "model+guardrail"


class _SignDroppingModel:
    """Rewrites with every figure present but the signs turned into words."""
    def complete(self, prompt):
        if "TASK: PARSE" in prompt:
            return '{"intent": "drivers", "metrics": [], "quarter_text": "Q3 2026", "sleeve": null, "requested_breakdown": null}'
        draft = prompt.split("DRAFT:", 1)[1].split("END DRAFT", 1)[0]
        return draft.replace("-", "").replace("+", "")


class _DirectionFlippingModel:
    def complete(self, prompt):
        if "TASK: PARSE" in prompt:
            return '{"intent": "performance", "metrics": [], "quarter_text": "Q3 2026", "sleeve": null, "requested_breakdown": null}'
        draft = prompt.split("DRAFT:", 1)[1].split("END DRAFT", 1)[0]
        return draft.replace("trailed", "outperformed")


@pytest.mark.parametrize("model", [_SignDroppingModel(), _DirectionFlippingModel()])
def test_lost_sign_or_flipped_direction_falls_back_to_draft(model):
    from pension_assistant.graph import build_graph
    from pension_assistant.store import FixtureStore
    out = build_graph(FixtureStore(FIXTURE), model).invoke({"question": "Did the fund beat its benchmark in Q3 2026?"})
    assert out["fallback_used"] is True
    assert "-6.8 bps" in out["final"] and "outperformed" not in out["final"]


def test_sleeve_name_is_not_a_region():
    model_parse = {"intent": "drivers", "metrics": ["selection_effect_bps"], "quarter_text": "Q3 2026",
                   "sleeve": "CE", "requested_breakdown": "region"}
    parse, source = validate_parse(model_parse, "What was the selection effect for Canadian equities in Q3 2026?")
    assert parse["requested_breakdown"] == "sleeve" and source == "model+guardrail"
    # a real regional question is still refused
    parse, _ = validate_parse({**model_parse, "sleeve": None},
                              "What was the selection effect by region in Q3 2026?")
    assert parse["requested_breakdown"] == "region or country"
