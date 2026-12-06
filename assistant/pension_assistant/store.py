"""
Read-only access to the approved REPORTING views.

Every query is a fixed template with bind parameters: the language model never
writes SQL and can only influence WHICH approved query runs and for which
quarter or sleeve, after Python has validated both. The Snowflake role used
(PENSION_ASSISTANT) can read REPORTING views only, so even a bug here cannot
touch RAW, ANALYTICS or GOVERNANCE.
"""
from __future__ import annotations

import json
import os
from pathlib import Path

QUERIES = {
    "context": """
        SELECT snapshot_id, quarter_label, reporting_date, published_at
        FROM PENSION_DB.REPORTING.V_LAST_APPROVED_SNAPSHOT""",
    "quarters": """
        SELECT quarter_label, period_end_date, snapshot_id
        FROM PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE
        ORDER BY period_end_date""",
    "performance": """
        SELECT quarter_label, period_end_date, fund_return_pct, benchmark_return_pct,
               active_return_bps, snapshot_id, definition_set
        FROM PENSION_DB.REPORTING.V_QUARTERLY_PERFORMANCE
        WHERE quarter_label = %(quarter)s""",
    "attribution": """
        SELECT sleeve_code, sleeve_name, allocation_bps, selection_bps,
               interaction_bps, total_bps, snapshot_id
        FROM PENSION_DB.REPORTING.V_ATTRIBUTION
        WHERE quarter_label = %(quarter)s
        ORDER BY sleeve_code""",
    "allocation": """
        SELECT sleeve_code, sleeve_name, as_of_date, market_value_cad,
               actual_weight_pct, policy_weight_pct, active_weight_pct, snapshot_id
        FROM PENSION_DB.REPORTING.V_ASSET_ALLOCATION
        WHERE quarter_label = %(quarter)s
        ORDER BY sleeve_code""",
    "status": """
        SELECT quarter_label, status, checks_run, checks_failed, snapshot_id, run_at
        FROM PENSION_DB.REPORTING.V_CLOSE_STATUS""",
    "definitions": """
        SELECT metric_id, metric_name, version, description, calculation, unit,
               supported_rollups, owner_role, effective_from
        FROM PENSION_DB.REPORTING.V_METRIC_DEFINITIONS
        ORDER BY metric_id""",
}


class SnowflakeStore:
    """Runs the approved queries as the read-only assistant service user."""

    def __init__(self, conn):
        self.conn = conn

    @classmethod
    def from_env(cls) -> "SnowflakeStore":
        import atexit
        import warnings
        import snowflake.connector  # imported here so tests don't need it

        # The connector's notice about a future default change; not relevant here
        warnings.filterwarnings("ignore", category=FutureWarning, module=r"snowflake\.connector.*")

        conn = snowflake.connector.connect(
            account=os.environ["SNOWFLAKE_ACCOUNT"],
            user=os.environ.get("SNOWFLAKE_USER", "PENSION_AI_SVC"),
            authenticator="SNOWFLAKE_JWT",
            private_key_file=os.path.expanduser(os.environ["SNOWFLAKE_PRIVATE_KEY_PATH"]),
            role=os.environ.get("SNOWFLAKE_ROLE", "PENSION_ASSISTANT"),
            warehouse=os.environ.get("SNOWFLAKE_WAREHOUSE", "PENSION_WH"),
            database="PENSION_DB",
            schema="REPORTING",
            session_parameters={"QUERY_TAG": "pension_assistant",
                                "STATEMENT_TIMEOUT_IN_SECONDS": 60},
        )
        atexit.register(conn.close)  # close the session cleanly when the program exits
        return cls(conn)

    def _rows(self, name: str, **params) -> list[dict]:
        cur = self.conn.cursor()
        try:
            cur.execute(QUERIES[name], params or None)
            cols = [c[0].lower() for c in cur.description]
            return [dict(zip(cols, r)) for r in cur.fetchall()]
        finally:
            cur.close()

    def context(self) -> dict | None:
        rows = self._rows("context")
        return rows[0] if rows else None

    def quarters(self) -> list[dict]:
        return self._rows("quarters")

    def performance(self, quarter: str) -> dict | None:
        rows = self._rows("performance", quarter=quarter)
        return rows[0] if rows else None

    def attribution(self, quarter: str) -> list[dict]:
        return self._rows("attribution", quarter=quarter)

    def allocation(self, quarter: str) -> list[dict]:
        return self._rows("allocation", quarter=quarter)

    def status(self) -> list[dict]:
        return self._rows("status")

    def definitions(self) -> list[dict]:
        return self._rows("definitions")


class FixtureStore:
    """Same interface, backed by a JSON file. Used by tests and offline demos."""

    def __init__(self, path: str | Path):
        self.data = json.loads(Path(path).read_text())

    def context(self):
        return self.data["context"]

    def quarters(self):
        return self.data["quarters"]

    def performance(self, quarter):
        return next((r for r in self.data["performance"] if r["quarter_label"] == quarter), None)

    def attribution(self, quarter):
        return [r for r in self.data["attribution"] if r["quarter_label"] == quarter]

    def allocation(self, quarter):
        return [r for r in self.data["allocation"] if r["quarter_label"] == quarter]

    def status(self):
        return self.data["status"]

    def definitions(self):
        return self.data["definitions"]
