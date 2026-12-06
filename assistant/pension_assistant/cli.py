"""
Ask the assistant from the terminal.

    python -m pension_assistant.cli "How did the fund do this quarter?"
    python -m pension_assistant.cli            # interactive
    python -m pension_assistant.cli --offline  # no Snowflake: uses the test fixture
"""
from __future__ import annotations

import argparse
from pathlib import Path

from .app import ask, build

FIXTURE = Path(__file__).resolve().parents[1] / "tests" / "fixture_q3_2026.json"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("question", nargs="*")
    ap.add_argument("--offline", action="store_true", help="use the test fixture and rule-based model")
    ap.add_argument("--trace", action="store_true", help="show how the question was handled")
    args = ap.parse_args()

    graph = build(str(FIXTURE) if args.offline else None)

    def run(q: str) -> None:
        out = ask(graph, q)
        print("\n" + out["final"] + "\n")
        if args.trace:
            p = out.get("parse", {})
            print(f"[intent={p.get('intent')} quarter={out.get('quarter')} sleeve={p.get('sleeve')} "
                  f"parse_source={out.get('parse_source')} verified={out.get('verified')} "
                  f"fallback={out.get('fallback_used')}]\n")

    if args.question:
        run(" ".join(args.question))
    else:
        print("Ask about fund performance (blank line to quit).")
        while (q := input("> ").strip()):
            run(q)


if __name__ == "__main__":
    main()
