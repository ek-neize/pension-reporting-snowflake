"""Build the assistant from environment settings."""
from __future__ import annotations

import os
from pathlib import Path

from .graph import build_graph
from .retrieval import load_methodology

DEFAULT_METHODOLOGY = Path(__file__).resolve().parents[2] / "docs" / "methodology.md"


def build(offline_fixture: str | None = None):
    methodology = load_methodology(os.environ.get("METHODOLOGY_PATH", DEFAULT_METHODOLOGY))
    if offline_fixture:
        from .llm import RuleBasedLLM
        from .store import FixtureStore
        return build_graph(FixtureStore(offline_fixture), RuleBasedLLM(), methodology)

    from .llm import CortexLLM
    from .store import SnowflakeStore
    store = SnowflakeStore.from_env()
    return build_graph(store, CortexLLM(store.conn), methodology)


def ask(graph, question: str) -> dict:
    return graph.invoke({"question": question})
