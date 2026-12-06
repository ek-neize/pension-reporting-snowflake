-- Fact: Brinson-Fachler attribution, one row per sleeve per month.
--   w = fund weight, W = policy weight, r = sleeve return, b = index return,
--   B = total benchmark return for the month
--   allocation  = (w - W) x (b - B)   did we hold more of what beat the benchmark?
--   selection   = W x (r - b)         did each sleeve beat its own index?
--   interaction = (w - W) x (r - b)   the overlap of the two decisions
-- For each month, the three effects summed over sleeves = fund return - benchmark return.
with base as (
    select
        sm.*,
        sum(sm.fund_weight * sm.sleeve_return)  over (partition by sm.month_start) as fund_return,
        sum(sm.policy_weight * sm.index_return) over (partition by sm.month_start) as benchmark_return
    from {{ ref('fct_sleeve_monthly') }} sm
)

select
    month_start,
    sleeve_code,
    fund_weight,
    policy_weight,
    sleeve_return,
    index_return,
    fund_return,
    benchmark_return,
    (fund_weight - policy_weight) * (index_return - benchmark_return) as allocation_effect,
    policy_weight * (sleeve_return - index_return)                    as selection_effect,
    (fund_weight - policy_weight) * (sleeve_return - index_return)    as interaction_effect
from base
