
  
    

create or replace transient table PENSION_DB.ANALYTICS.mart_quarterly_performance
    
    
    
    
    

    as (-- Mart: one row per quarter. The headline answer to
-- "How did the fund perform against its benchmark this quarter?"
with fund as (
    select
        date_trunc('quarter', valuation_date)        as quarter_start,
        min(valuation_date)                          as first_day,
        max(valuation_date)                          as period_end_date,
        count(*)                                     as business_days,
        exp(sum(ln(1 + daily_return))) - 1           as fund_return  -- chain-link
    from PENSION_DB.ANALYTICS.fct_fund_daily
    group by date_trunc('quarter', valuation_date)
),

benchmark as (
    select
        date_trunc('quarter', month_start)           as quarter_start,
        count(*)                                     as months,
        exp(sum(ln(1 + benchmark_return))) - 1       as benchmark_return
    from PENSION_DB.ANALYTICS.fct_benchmark_monthly
    group by date_trunc('quarter', month_start)
)

select
    f.quarter_start,
    'Q' || quarter(f.quarter_start)::varchar || ' ' || year(f.quarter_start)::varchar
                                                     as quarter_label,
    f.period_end_date,
    f.business_days,
    b.months                                         as benchmark_months,
    f.fund_return,
    b.benchmark_return,
    (f.fund_return - b.benchmark_return) * 10000     as active_return_bps
from fund f
join benchmark b
    on b.quarter_start = f.quarter_start
    )
;


  