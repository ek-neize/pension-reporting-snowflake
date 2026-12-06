-- Mart: one row per sleeve per quarter. "What drove the difference?"
-- Monthly effects can't simply be added: returns compound, so the sum of
-- monthly effects drifts from the quarter's active return. Carino linking
-- scales each month's effects by k_month / k_quarter so they add up exactly.
--   k = (ln(1 + R) - ln(1 + B)) / (R - B), or 1 / (1 + R) when R = B
with months as (
    select distinct month_start, fund_return, benchmark_return
    from {{ ref('fct_attribution_monthly') }}
),

quarters as (
    select
        date_trunc('quarter', month_start)           as quarter_start,
        exp(sum(ln(1 + fund_return))) - 1            as fund_return,
        exp(sum(ln(1 + benchmark_return))) - 1       as benchmark_return
    from months
    group by date_trunc('quarter', month_start)
),

k_month as (
    select
        month_start,
        case when abs(fund_return - benchmark_return) < 1e-12
             then 1 / (1 + fund_return)
             else (ln(1 + fund_return) - ln(1 + benchmark_return)) / (fund_return - benchmark_return)
        end as k
    from months
),

k_quarter as (
    select
        quarter_start,
        case when abs(fund_return - benchmark_return) < 1e-12
             then 1 / (1 + fund_return)
             else (ln(1 + fund_return) - ln(1 + benchmark_return)) / (fund_return - benchmark_return)
        end as k
    from quarters
)

select
    kq.quarter_start,
    'Q' || quarter(kq.quarter_start)::varchar || ' ' || year(kq.quarter_start)::varchar as quarter_label,
    a.sleeve_code,
    d.sleeve_name,
    sum(a.allocation_effect  * km.k / kq.k) * 10000 as allocation_bps,
    sum(a.selection_effect   * km.k / kq.k) * 10000 as selection_bps,
    sum(a.interaction_effect * km.k / kq.k) * 10000 as interaction_bps,
    sum((a.allocation_effect + a.selection_effect + a.interaction_effect) * km.k / kq.k) * 10000
                                                    as total_bps
from {{ ref('fct_attribution_monthly') }} a
join k_month km
    on km.month_start = a.month_start
join k_quarter kq
    on kq.quarter_start = date_trunc('quarter', a.month_start)
join {{ ref('dim_sleeve') }} d
    on d.sleeve_code = a.sleeve_code
group by kq.quarter_start, a.sleeve_code, d.sleeve_name
