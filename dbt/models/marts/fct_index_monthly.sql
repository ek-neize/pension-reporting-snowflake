-- Fact: one row per index per month. Daily index returns chain-linked.
select
    date_trunc('month', return_date)              as month_start,
    index_code,
    exp(sum(ln(1 + daily_return::double))) - 1    as index_return,
    count(*)                                      as trading_days
from {{ ref('stg_benchmark_returns') }}
group by date_trunc('month', return_date), index_code
