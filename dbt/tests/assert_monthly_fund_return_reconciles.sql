-- Fails if start-of-month weights x sleeve returns don't reproduce the fund's
-- monthly return from the daily TWR. If cash flows ever arrive mid-month,
-- this fails and the attribution method must move to daily or weekly periods.
select a.month_start, a.fund_return as weighted_return, f.fund_return as twr_return
from (select distinct month_start, fund_return from {{ ref('fct_attribution_monthly') }}) a
join (
    select date_trunc('month', valuation_date) as month_start,
           exp(sum(ln(1 + daily_return))) - 1 as fund_return
    from {{ ref('fct_fund_daily') }}
    group by date_trunc('month', valuation_date)
) f on f.month_start = a.month_start
where abs(a.fund_return - f.fund_return) > 0.0000000001
