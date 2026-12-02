"""
generate_data.py
Simulates one quarter (Q3 2026) of daily data for a Canadian pension fund
with three sleeves, and writes four CSV files for loading into Snowflake RAW.

Design choice: daily returns are random, but they are scaled so that each
month compounds to exactly the monthly returns in the Lesson 2 answer key.
So the SQL in Lesson 4 must reproduce: fund 1.6765%, benchmark 1.7447%.

Run:  python scripts/generate_data.py
Out:  data/raw/sleeves.csv, valuations.csv, cash_flows.csv, benchmark_returns.csv
"""

from pathlib import Path

import numpy as np
import pandas as pd

rng = np.random.default_rng(seed=42)  # fixed seed: same data every run
OUT = Path("data/raw")
OUT.mkdir(parents=True, exist_ok=True)

# ---------------------------------------------------------------------
# 1. Reference data: sleeves, their benchmark index and policy weight
# ---------------------------------------------------------------------
sleeves = pd.DataFrame(
    {
        "sleeve_code": ["CE", "GE", "FI"],
        "sleeve_name": ["Canadian Equities", "Global Equities", "Fixed Income"],
        "benchmark_index_code": ["SPTSX", "MSCI_WXC", "FTSE_UNIV"],
        "policy_weight": [0.25, 0.40, 0.35],
        "opening_mv_cad": [25_000_000.00, 40_000_000.00, 35_000_000.00],
    }
)

# Monthly targets from the Lesson 2 answer key (decimals)
fund_monthly = {
    "CE": [0.020, -0.010, 0.015],
    "GE": [0.030, 0.005, -0.020],
    "FI": [0.005, 0.008, 0.003],
}
index_monthly = {
    "SPTSX": [0.018, -0.012, 0.016],
    "MSCI_WXC": [0.027, 0.006, -0.018],
    "FTSE_UNIV": [0.006, 0.007, 0.004],
}
daily_vol = {"CE": 0.009, "GE": 0.008, "FI": 0.003}  # typical daily volatility

# ---------------------------------------------------------------------
# 2. Calendar: weekdays only (simplification: holidays ignored)
# ---------------------------------------------------------------------
opening_date = pd.Timestamp("2026-06-30")
days = pd.bdate_range("2026-07-01", "2026-09-30")
months = [7, 8, 9]


def scale_to_target(noise: np.ndarray, target: float) -> np.ndarray:
    """Shift random daily log-returns so they compound exactly to `target`."""
    shift = (np.log1p(target) - noise.sum()) / len(noise)
    return np.expm1(noise + shift)


# ---------------------------------------------------------------------
# 3. Daily returns: index first, then each sleeve tracks its index
# ---------------------------------------------------------------------
index_daily = {}
sleeve_daily = {}
for _, s in sleeves.iterrows():
    code, idx = s.sleeve_code, s.benchmark_index_code
    idx_parts, slv_parts = [], []
    for m_i, m in enumerate(months):
        n = int((days.month == m).sum())
        idx_noise = rng.normal(0, daily_vol[code], n)
        idx_r = scale_to_target(idx_noise, index_monthly[idx][m_i])
        # Sleeve = index + small tracking noise, then scaled to its own target
        slv_noise = np.log1p(idx_r) + rng.normal(0, daily_vol[code] / 5, n)
        slv_r = scale_to_target(slv_noise, fund_monthly[code][m_i])
        idx_parts.append(idx_r)
        slv_parts.append(slv_r)
    index_daily[idx] = np.concatenate(idx_parts)
    sleeve_daily[code] = np.concatenate(slv_parts)

# ---------------------------------------------------------------------
# 4. Cash flows: start of day, invested immediately
# ---------------------------------------------------------------------
cash_flows = pd.DataFrame(
    {
        "flow_date": ["2026-08-03", "2026-09-01"],  # first business day of month
        "sleeve_code": ["GE", "FI"],
        "flow_type": ["CONTRIBUTION", "BENEFIT_PAYMENT"],
        "amount_cad": [5_000_000.00, -3_000_000.00],
    }
)
cf_lookup = {
    (pd.Timestamp(r.flow_date), r.sleeve_code): r.amount_cad
    for r in cash_flows.itertuples()
}

# ---------------------------------------------------------------------
# 5. Valuations: MV_end = (MV_prev + CF) * (1 + r)
# ---------------------------------------------------------------------
rows = []
for _, s in sleeves.iterrows():
    mv = s.opening_mv_cad
    rows.append((opening_date, s.sleeve_code, mv))
    for i, d in enumerate(days):
        cf = cf_lookup.get((d, s.sleeve_code), 0.0)
        mv = (mv + cf) * (1 + sleeve_daily[s.sleeve_code][i])
        rows.append((d, s.sleeve_code, mv))
valuations = pd.DataFrame(rows, columns=["valuation_date", "sleeve_code", "market_value_cad"])
valuations["valuation_date"] = valuations["valuation_date"].dt.strftime("%Y-%m-%d")
valuations["market_value_cad"] = valuations["market_value_cad"].round(2)

bench = pd.concat(
    [
        pd.DataFrame({"return_date": days.strftime("%Y-%m-%d"), "index_code": k, "daily_return": v.round(10)})
        for k, v in index_daily.items()
    ]
)

# ---------------------------------------------------------------------
# 6. Write CSVs
# ---------------------------------------------------------------------
sleeves.drop(columns="opening_mv_cad").to_csv(OUT / "sleeves.csv", index=False)
valuations.to_csv(OUT / "valuations.csv", index=False)
cash_flows.to_csv(OUT / "cash_flows.csv", index=False)
bench.to_csv(OUT / "benchmark_returns.csv", index=False)

print(f"sleeves.csv            {len(sleeves):>4} rows")
print(f"valuations.csv         {len(valuations):>4} rows")
print(f"cash_flows.csv         {len(cash_flows):>4} rows")
print(f"benchmark_returns.csv  {len(bench):>4} rows")
