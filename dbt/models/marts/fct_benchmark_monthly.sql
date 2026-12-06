-- Fact: one row per month for the policy benchmark.
-- Each index's monthly return is weighted by its sleeve's policy weight
-- (benchmark rebalanced monthly).
select
    i.month_start,
    sum(s.policy_weight * i.index_return) as benchmark_return,
    count(*)                              as index_count
from {{ ref('fct_index_monthly') }} i
join {{ ref('dim_sleeve') }} s
    on s.benchmark_index_code = i.index_code
group by i.month_start
