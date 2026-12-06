# Performance methodology

## Assumptions
- Reporting currency is CAD. Foreign assets and indexes are converted to CAD.
- Valuations are taken at the end of each day.
- Cash flows occur at the start of the day and are invested immediately.
- Fund return is a time-weighted return (TWR), chain-linked from daily sub-period returns.
- The benchmark is rebalanced monthly to policy weights: 25% Canadian equities,
  40% global equities, 35% fixed income.
- Active return = fund quarter TWR minus benchmark quarter return, reported in basis points.

## Formulas
- Sub-period return: r = End MV / (Start MV + Cash flow) - 1
- Quarter TWR: (1 + r1) × (1 + r2) × ... × (1 + rn) - 1
- Active return (bps): (Fund TWR - Benchmark return) × 10,000

## Attribution
- Method: Brinson-Fachler, calculated monthly for each sleeve, because the benchmark rebalances monthly.
- Allocation effect = (fund weight - policy weight) × (sleeve index return - total benchmark return).
- Selection effect = policy weight × (sleeve return - sleeve index return).
- Interaction effect = (fund weight - policy weight) × (sleeve return - sleeve index return).
- Fund weights are each sleeve's share of the fund's invested base on the first business day of the month.
- Monthly effects are linked to the quarter with Carino factors, so they sum exactly to active return.
- Assumption: cash flows arrive only on a month's first business day. A dbt test fails if this stops holding.

## Publication
- Results are published only by GOVERNANCE.RUN_QUARTER_CLOSE, after all close checks pass.
- Each snapshot records the metric definition versions in force when it was published.
- Reports and the assistant read only the published REPORTING views.

## Validation
Q3 2026 was calculated by hand in `q3_2026_answer_key.xlsx` before any SQL was written.
The SQL implementation must match these figures to 4 decimal places.

| Month     | Invested base ($M) | Ending MV ($M) | Fund return | Benchmark return |
|-----------|-------------------:|---------------:|------------:|-----------------:|
| July      | 100.0000           | 101.8750       | 1.8750%     | 1.7400%          |
| August    | 106.8750           | 107.1324       | 0.2408%     | 0.1850%          |
| September | 104.1324           | 103.6798       | -0.4346%    | -0.1800%         |
| **Q3 2026** |                  |                | **1.6765%** | **1.7447%**      |

**Active return: -6.8 bps**
