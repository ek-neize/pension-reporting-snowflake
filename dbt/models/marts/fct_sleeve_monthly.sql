-- Fact: one row per sleeve per month: the inputs to attribution.
--   fund_weight:   sleeve's share of the fund's invested base on the month's first day
--   sleeve_return: sleeve's daily returns chain-linked over the month
--   index_return:  the sleeve's benchmark index over the same month
-- Cash flows only arrive on a month's first business day in this data, so
-- start-of-month weights x sleeve returns reproduce the fund return exactly.
-- A test (assert_monthly_fund_return_reconciles) proves it every build.
with daily as (
    select
        date_trunc('month', valuation_date) as month_start,
        valuation_date,
        sleeve_code,
        invested_base_cad,
        daily_return,
        row_number() over (
            partition by sleeve_code, date_trunc('month', valuation_date)
            order by valuation_date
        ) as day_in_month
    from {{ ref('fct_sleeve_daily') }}
),

sleeve_month as (
    select
        month_start,
        sleeve_code,
        max(case when day_in_month = 1 then invested_base_cad end) as opening_base_cad,
        exp(sum(ln(1 + daily_return))) - 1                          as sleeve_return
    from daily
    group by month_start, sleeve_code
)

select
    sm.month_start,
    sm.sleeve_code,
    sm.opening_base_cad,
    sm.opening_base_cad::double
        / sum(sm.opening_base_cad::double) over (partition by sm.month_start) as fund_weight,
    s.policy_weight,
    sm.sleeve_return,
    i.index_return
from sleeve_month sm
join {{ ref('dim_sleeve') }} s
    on s.sleeve_code = sm.sleeve_code
join {{ ref('fct_index_monthly') }} i
    on  i.month_start = sm.month_start
    and i.index_code  = s.benchmark_index_code
