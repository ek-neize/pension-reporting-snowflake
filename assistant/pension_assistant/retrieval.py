"""
Retrieval over approved definitions and methodology.

Sources: the current metric catalog (REPORTING.V_METRIC_DEFINITIONS) and
docs/methodology.md, split into sections. Scoring is simple word overlap,
which is transparent and enough for a catalog this size; Snowflake Cortex
Search is the drop-in upgrade for a large document set.
"""
from __future__ import annotations

import re
from pathlib import Path

_WORD = re.compile(r"[a-z][a-z\-]+")
_STOP = set("the a an of and or to in on for is are was were what how does do did this that with by as at be it its from".split())


def _tokens(text: str) -> set[str]:
    return {w for w in _WORD.findall(text.lower()) if w not in _STOP and len(w) > 2}


def load_methodology(path: str | Path | None) -> list[dict]:
    if not path or not Path(path).exists():
        return []
    docs, title, buf = [], "Methodology", []
    for line in Path(path).read_text().splitlines():
        if line.startswith("#"):
            if buf:
                docs.append({"source": f"docs/methodology.md > {title}", "text": " ".join(buf)})
            title, buf = line.lstrip("#").strip(), []
        elif line.strip():
            buf.append(line.strip().lstrip("-* ").strip())
    if buf:
        docs.append({"source": f"docs/methodology.md > {title}", "text": " ".join(buf)})
    return docs


def definition_docs(definitions: list[dict]) -> list[dict]:
    return [{
        "source": f"Metric catalog: {d['metric_id']} v{d['version']}",
        "metric_id": d["metric_id"],
        "version": d["version"],
        "text": f"{d['metric_name']}. {d['description']} Calculation: {d['calculation']}. "
                f"Unit: {d['unit']}. Reported at: {d['supported_rollups']}. Owner: {d['owner_role']}.",
    } for d in definitions]


def retrieve(question: str, metric_ids: list[str], definitions: list[dict],
             methodology: list[dict], k: int = 3) -> list[dict]:
    q = _tokens(question)
    scored = []
    for doc in definition_docs(definitions) + methodology:
        score = len(q & _tokens(doc["text"] + " " + doc["source"]))
        if doc.get("metric_id") in metric_ids:
            score += 5                      # the metrics the question is about come first
        if score:
            scored.append((score, doc))
    scored.sort(key=lambda s: -s[0])
    return [d for _, d in scored[:k]]
