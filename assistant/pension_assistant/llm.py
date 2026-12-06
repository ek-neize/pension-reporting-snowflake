"""
The language model, behind one small interface: complete(prompt) -> str.
Swapping Cortex for another provider means writing one more class here.
"""
from __future__ import annotations

import json
import os
import re

_MODEL_NAME = re.compile(r"^[a-z0-9][a-z0-9.\-]{1,60}$")


def _unwrap(value) -> str:
    """
    AI_COMPLETE can come back JSON-encoded: the text wrapped in double quotes,
    with inner quotes escaped (\\"). Decode it so callers get plain text.
    """
    if value is None:
        return ""
    text = str(value).strip()
    if len(text) >= 2 and text[0] == '"' and text[-1] == '"':
        try:
            decoded = json.loads(text)
            if isinstance(decoded, str):
                return decoded
        except json.JSONDecodeError:
            pass
    return text


class CortexLLM:
    """Calls Snowflake Cortex AI_COMPLETE through the assistant's own connection."""

    def __init__(self, conn, model: str | None = None, max_tokens: int = 900):
        self.conn = conn
        self.model = model or os.environ.get("CORTEX_MODEL", "claude-haiku-4-5")
        if not _MODEL_NAME.match(self.model):
            raise ValueError(f"Invalid model name: {self.model!r}")
        self.max_tokens = int(max_tokens)

    def complete(self, prompt: str) -> str:
        # Model name and parameters are validated constants; the prompt is bound.
        sql = (
            f"SELECT AI_COMPLETE('{self.model}', %(prompt)s, "
            f"{{'temperature': 0, 'max_tokens': {self.max_tokens}}})"
        )
        cur = self.conn.cursor()
        try:
            cur.execute(sql, {"prompt": prompt})
            return _unwrap(cur.fetchone()[0])
        finally:
            cur.close()


class RuleBasedLLM:
    """
    Stand-in model for tests and offline runs. It answers the two prompt types
    the graph sends: question parsing (returns JSON) and answer writing
    (returns the deterministic draft it is given).
    """

    def complete(self, prompt: str) -> str:
        if "TASK: PARSE" in prompt:
            from .parsing import rule_parse
            import json
            question = prompt.split("QUESTION:", 1)[1].strip()
            return json.dumps(rule_parse(question))
        if "DRAFT:" in prompt:
            return prompt.split("DRAFT:", 1)[1].split("END DRAFT", 1)[0].strip()
        return ""
