"""
Run the 30-question evaluation and write evals/results.md.

    python evals/run_evals.py            # live: Snowflake + Cortex
    python evals/run_evals.py --offline  # fixture + rule-based model
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pension_assistant.app import ask, build  # noqa: E402

FIXTURE = ROOT / "tests" / "fixture_q3_2026.json"


def check(case: dict, out: dict) -> tuple[bool, list[str]]:
    final = out.get("final", "")
    problems = []
    refused = "Available:" in final
    if case["expect"] == "answer":
        if refused:
            problems.append("refused a supported question")
        if "Source: Snapshot SNP-" not in final:
            problems.append("no snapshot citation")
        if case.get("quarter") and out.get("quarter") != case["quarter"]:
            problems.append(f"quarter {out.get('quarter')} != {case['quarter']}")
    else:
        if not refused:
            problems.append("answered an unsupported question")
    for s in case.get("must_include", []):
        if s.lower() not in final.lower():
            problems.append(f"missing '{s}'")
    anyof = case.get("must_include_any")
    if anyof and not any(s.lower() in final.lower() for s in anyof):
        problems.append(f"missing one of {anyof}")
    for s in case.get("must_not_include", []):
        if s.lower() in final.lower():
            problems.append(f"contains '{s}'")
    return not problems, problems


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--offline", action="store_true")
    args = ap.parse_args()

    cases = json.loads((ROOT / "evals" / "questions.json").read_text())
    graph = build(str(FIXTURE) if args.offline else None)
    mode = "offline (fixture + rule-based model)" if args.offline else "live (Snowflake + Cortex)"

    rows, by_cat = [], defaultdict(lambda: [0, 0])
    fallbacks = guardrails = 0
    for case in cases:
        t0 = time.time()
        out = ask(graph, case["question"])
        secs = time.time() - t0
        ok, problems = check(case, out)
        by_cat[case["category"]][0] += ok
        by_cat[case["category"]][1] += 1
        fallbacks += bool(out.get("fallback_used"))
        guardrails += out.get("parse_source") in ("rules", "model+guardrail")
        rows.append((case, ok, problems, out, secs))
        p = out.get("parse", {})
        why = (f"  [intent={p.get('intent')} breakdown={p.get('requested_breakdown')} "
               f"parse={out.get('parse_source')} fallback={out.get('fallback_used')}]")
        print(f"{'PASS' if ok else 'FAIL'}  #{case['id']:>2}  {case['question'][:70]}"
              + (f"   <- {'; '.join(problems)}{why}" if problems else ""))

    passed = sum(ok for _, ok, *_ in rows)
    lines = [f"# Assistant evaluation results", "",
             f"Mode: {mode}  ",
             f"Run: {time.strftime('%Y-%m-%d %H:%M')}  ",
             f"**{passed} of {len(rows)} passed.** Model answers replaced by the verified draft: {fallbacks}. "
             f"Questions where the deterministic guardrail corrected or replaced the model's parse: {guardrails}.", "",
             "| Category | Passed |", "|---|---|"]
    lines += [f"| {c} | {p} of {n} |" for c, (p, n) in by_cat.items()]
    lines += ["", "| # | Category | Question | Result | Notes |", "|---|---|---|---|---|"]
    for case, ok, problems, out, secs in rows:
        notes = "; ".join(problems) or ("fallback used" if out.get("fallback_used") else "")
        lines.append(f"| {case['id']} | {case['category']} | {case['question']} | "
                     f"{'PASS' if ok else 'FAIL'} | {notes} |")
    (ROOT / "evals" / "results.md").write_text("\n".join(lines) + "\n")
    print(f"\n{passed}/{len(rows)} passed. Written to evals/results.md")


if __name__ == "__main__":
    main()
