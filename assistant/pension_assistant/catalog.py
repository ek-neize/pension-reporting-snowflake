"""
The approved menu: which metrics the assistant may report, at which levels.
Anything not listed here is refused with an explanation of what IS available.
This mirrors the metric catalog in GOVERNANCE.METRIC_DEFINITIONS.
"""

SLEEVES = {
    "CE": "Canadian Equities",
    "GE": "Global Equities",
    "FI": "Fixed Income",
}

# metric_id -> how it is reported
METRICS = {
    "quarterly_twr":          {"label": "Fund return",        "levels": {"fund"},           "unit": "pct"},
    "benchmark_return":       {"label": "Benchmark return",   "levels": {"fund"},           "unit": "pct"},
    "active_return_bps":      {"label": "Active return",      "levels": {"fund"},           "unit": "bps"},
    "allocation_effect_bps":  {"label": "Allocation effect",  "levels": {"fund", "sleeve"}, "unit": "bps"},
    "selection_effect_bps":   {"label": "Selection effect",   "levels": {"fund", "sleeve"}, "unit": "bps"},
    "interaction_effect_bps": {"label": "Interaction effect", "levels": {"fund", "sleeve"}, "unit": "bps"},
    "asset_allocation":       {"label": "Asset allocation",   "levels": {"fund", "sleeve"}, "unit": "pct"},
    "market_value":           {"label": "Market value",       "levels": {"fund", "sleeve"}, "unit": "cad"},
}

SUPPORTED_BREAKDOWNS = ("total fund", "asset-class sleeve (Canadian Equities, Global Equities, Fixed Income)")

INTENTS = ("performance", "drivers", "allocation", "definition", "status", "out_of_scope")

SUPPORTED_SUMMARY = (
    "Available: quarterly fund return, benchmark return and active return for the total fund; "
    "allocation, selection and interaction effects for the total fund or by asset-class sleeve "
    "(Canadian Equities, Global Equities, Fixed Income); quarter-end asset mix and market value "
    "by sleeve; approved metric definitions; and the status of the latest quarter close."
)
