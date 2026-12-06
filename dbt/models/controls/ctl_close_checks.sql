-- Control: one row per quarter per close check (8 checks).
-- Built as a VIEW so it always reads the latest data: a stale table could
-- report PASS on data that has since gone wrong.
-- The publish procedure (sql/03_governance.sql) reads this view and only
-- publishes a quarter when every check passes.

with quarters as (
    select distinct date_trunc('quarter', valuation_date) as quarter_start
    from {{ ref('fct_fund_daily') }}
),

q as (
    select
        quarter_start,
        'Q' || quarter(quarter_start)::varchar || ' ' || year(quarter_start)::varchar as quarter_label
    from quarters
),

-- Business days in each quarter, taken from the valuation dates
val_days as (
    select distinct date_trunc('quarter', valuation_date) as quarter_start, valuation_date
    from {{ ref('stg_valuations') }}
),

-- 1. Duplicate sleeve-days in valuations
dup_val as (
    select date_trunc('quarter', valuation_date) as quarter_start, count(*) as n
    from (
        select valuation_date, sleeve_code
        from {{ ref('stg_valuations') }}
        group by valuation_date, sleeve_code
        having count(*) > 1
    ) d
    group by date_trunc('quarter', valuation_date)
),

-- 2. Duplicate index-days in benchmark returns
dup_bm as (
    select date_trunc('quarter', return_date) as quarter_start, count(*) as n
    from (
        select return_date, index_code
        from {{ ref('stg_benchmark_returns') }}
        group by return_date, index_code
        having count(*) > 1
    ) d
    group by date_trunc('quarter', return_date)
),

-- 3. Missing valuations: every sleeve should have a value on every business day
missing_val as (
    select
        vd.quarter_start,
        count(*) as n
    from val_days vd
    cross join (select sleeve_code from {{ ref('dim_sleeve') }}) s
    left join {{ ref('stg_valuations') }} v
        on  v.valuation_date = vd.valuation_date
        and v.sleeve_code    = s.sleeve_code
    where v.valuation_date is null
    group by vd.quarter_start
),

-- 4. Missing benchmark returns: every index should have a return on every business day
missing_bm as (
    select
        vd.quarter_start,
        count(*) as n
    from val_days vd
    cross join (select distinct benchmark_index_code from {{ ref('dim_sleeve') }}) i
    left join {{ ref('stg_benchmark_returns') }} b
        on  b.return_date = vd.valuation_date
        and b.index_code  = i.benchmark_index_code
    where b.return_date is null
    group by vd.quarter_start
),

-- 5. Policy weights must add up to 100%
weights as (
    select abs(sum(policy_weight) - 1) as gap
    from {{ ref('dim_sleeve') }}
),

-- 6. Fund value must equal the sum of sleeve values from RAW, every day
fund_sum as (
    select date_trunc('quarter', f.valuation_date) as quarter_start, count(*) as n
    from {{ ref('fct_fund_daily') }} f
    join (
        select valuation_date, sum(market_value_cad) as raw_total
        from {{ ref('stg_valuations') }}
        group by valuation_date
    ) r on r.valuation_date = f.valuation_date
    where abs(f.mv_end_cad - r.raw_total) > 0.01
    group by date_trunc('quarter', f.valuation_date)
),

-- 7. Roll-forward: opening value + all cash flows + investment gain = closing value.
--    Cash flows come straight from RAW, so a flow dated on a day with no
--    valuation (or for an unknown sleeve) breaks the reconciliation.
rollforward as (
    select
        f.quarter_start,
        f.closing - (f.opening + coalesce(c.cash_flows, 0) + f.gain) as difference_cad
    from (
        select
            date_trunc('quarter', valuation_date)                          as quarter_start,
            max(case when valuation_date = first_day then mv_start_cad end) as opening,
            max(case when valuation_date = last_day  then mv_end_cad  end) as closing,
            sum(mv_end_cad - invested_base_cad)                            as gain
        from (
            select *,
                   min(valuation_date) over (partition by date_trunc('quarter', valuation_date)) as first_day,
                   max(valuation_date) over (partition by date_trunc('quarter', valuation_date)) as last_day
            from {{ ref('fct_fund_daily') }}
        ) x
        group by date_trunc('quarter', valuation_date)
    ) f
    left join (
        select date_trunc('quarter', flow_date) as quarter_start, sum(amount_cad) as cash_flows
        from {{ ref('stg_cash_flows') }}
        group by date_trunc('quarter', flow_date)
    ) c on c.quarter_start = f.quarter_start
),

-- 8. Attribution effects must add up to the active return
attribution as (
    select q.quarter_label, q.active_return_bps - coalesce(a.effects_bps, 0) as gap_bps
    from {{ ref('mart_quarterly_performance') }} q
    left join (
        select quarter_label, sum(total_bps) as effects_bps
        from {{ ref('mart_attribution') }}
        group by quarter_label
    ) a on a.quarter_label = q.quarter_label
),

results as (
    select q.quarter_label, 'NO_DUPLICATE_VALUATIONS' as check_name, 'Duplicates' as check_category,
           coalesce(d.n, 0) as observed_value, '0 duplicate sleeve-days' as threshold,
           coalesce(d.n, 0) = 0 as passed
    from q left join dup_val d on d.quarter_start = q.quarter_start

    union all
    select q.quarter_label, 'NO_DUPLICATE_BENCHMARK_RETURNS', 'Duplicates',
           coalesce(d.n, 0), '0 duplicate index-days', coalesce(d.n, 0) = 0
    from q left join dup_bm d on d.quarter_start = q.quarter_start

    union all
    select q.quarter_label, 'COMPLETE_VALUATIONS', 'Completeness',
           coalesce(m.n, 0), '0 missing sleeve-days', coalesce(m.n, 0) = 0
    from q left join missing_val m on m.quarter_start = q.quarter_start

    union all
    select q.quarter_label, 'COMPLETE_BENCHMARK_RETURNS', 'Completeness',
           coalesce(m.n, 0), '0 missing index-days', coalesce(m.n, 0) = 0
    from q left join missing_bm m on m.quarter_start = q.quarter_start

    union all
    select q.quarter_label, 'POLICY_WEIGHTS_SUM_TO_ONE', 'Roll-up',
           w.gap, 'gap from 100% < 0.000001', w.gap < 0.000001
    from q cross join weights w

    union all
    select q.quarter_label, 'FUND_EQUALS_SUM_OF_SLEEVES', 'Roll-up',
           coalesce(s.n, 0), '0 days off by more than $0.01', coalesce(s.n, 0) = 0
    from q left join fund_sum s on s.quarter_start = q.quarter_start

    union all
    select q.quarter_label, 'MV_ROLLFORWARD_RECONCILES', 'Reconciliation',
           r.difference_cad, 'difference within $0.01', abs(r.difference_cad) <= 0.01
    from q left join rollforward r on r.quarter_start = q.quarter_start

    union all
    select q.quarter_label, 'ATTRIBUTION_RECONCILES', 'Reconciliation',
           a.gap_bps, 'effects within 0.01 bps of active return',
           coalesce(abs(a.gap_bps) <= 0.01, false)
    from q left join attribution a on a.quarter_label = q.quarter_label
)

select
    quarter_label,
    check_name,
    check_category,
    observed_value,
    threshold,
    case when passed then 'PASS' else 'FAIL' end as status
from results
