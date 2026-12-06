-- Fails if, for any quarter, allocation + selection + interaction summed over
-- sleeves differs from the mart's active return by more than 0.01 bps.
select q.quarter_label, q.active_return_bps, a.effects_bps
from {{ ref('mart_quarterly_performance') }} q
join (
    select quarter_label, sum(total_bps) as effects_bps
    from {{ ref('mart_attribution') }}
    group by quarter_label
) a on a.quarter_label = q.quarter_label
where abs(q.active_return_bps - a.effects_bps) > 0.01
