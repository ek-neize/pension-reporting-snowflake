
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  -- Fails unless Q3 2026 matches the hand-calculated answer key
-- (docs/q3_2026_answer_key.xlsx): fund 1.6765%, benchmark 1.7447%, active -6.8 bps.
-- Tolerance = half of the last decimal place shown in the answer key.
with q3 as (
    select *
    from PENSION_DB.ANALYTICS.mart_quarterly_performance
    where quarter_label = 'Q3 2026'
),

row_check as (
    select count(*) as n from q3
)

select 'Q3 2026 row is missing' as problem
from row_check
where n = 0

union all

select 'Figures do not match the answer key' as problem
from q3
where abs(fund_return * 100 - 1.6765)      > 0.00005
   or abs(benchmark_return * 100 - 1.7447) > 0.00005
   or abs(active_return_bps - (-6.8))      > 0.05
  
  
      
    ) dbt_internal_test