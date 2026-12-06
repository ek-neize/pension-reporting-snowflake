"""One formatting rule for every figure, matching the Power BI page:
percentages to 2 decimals, basis points to 1 decimal, weights to 1 decimal."""


def pct(decimal_or_pct: float, already_pct: bool = False, dp: int = 2) -> str:
    v = decimal_or_pct if already_pct else decimal_or_pct * 100
    return f"{v:.{dp}f}%"


def bps(v: float, signed: bool = True) -> str:
    return f"{v:+.1f} bps" if signed else f"{v:.1f} bps"


def cad(v: float) -> str:
    return f"${v:,.0f}"
