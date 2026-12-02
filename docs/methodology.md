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

## Validation
Q3 2026 was calculated by hand in `q3_2026_answer_key.xlsx`:
fund 1.6765%, benchmark 1.7447%, active -6.8 bps.
The SQL implementation must match these figures to 4 decimal places.
