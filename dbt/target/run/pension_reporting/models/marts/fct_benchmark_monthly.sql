
  
    

create or replace transient table PENSION_DB.ANALYTICS.fct_benchmark_monthly
    
    
    
    
    

    as (-- Fact: one row per month for the policy benchmark.
-- Each index's daily returns are chain-linked into a monthly return,
-- then weighted by policy weight (benchmark rebalanced monthly).
with index_monthly as (
    select
        date_trunc('month', return_date)              as month_start,
        index_code,
        exp(sum(ln(1 + daily_return::double))) - 1    as index_return,
        count(*)                                      as trading_days
    from PENSION_DB.ANALYTICS.stg_benchmark_returns
    group by date_trunc('month', return_date), index_code
)

select
    i.month_start,
    sum(s.policy_weight * i.index_return) as benchmark_return,
    count(*)                              as index_count
from index_monthly i
join PENSION_DB.ANALYTICS.dim_sleeve s
    on s.benchmark_index_code = i.index_code
group by i.month_start
    )
;


  