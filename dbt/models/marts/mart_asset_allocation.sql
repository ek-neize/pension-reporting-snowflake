-- Mart: one row per sleeve per quarter-end: actual mix vs policy mix.
with quarter_end as (
    select date_trunc('quarter', valuation_date) as quarter_start, max(valuation_date) as as_of_date
    from {{ ref('fct_sleeve_daily') }}
    group by date_trunc('quarter', valuation_date)
)

select
    qe.quarter_start,
    'Q' || quarter(qe.quarter_start)::varchar || ' ' || year(qe.quarter_start)::varchar as quarter_label,
    qe.as_of_date,
    f.sleeve_code,
    d.sleeve_name,
    f.mv_end_cad                                                            as market_value_cad,
    f.mv_end_cad::double / sum(f.mv_end_cad::double) over (partition by qe.quarter_start) as actual_weight,
    d.policy_weight,
    f.mv_end_cad::double / sum(f.mv_end_cad::double) over (partition by qe.quarter_start)
        - d.policy_weight                                                   as active_weight
from quarter_end qe
join {{ ref('fct_sleeve_daily') }} f
    on f.valuation_date = qe.as_of_date
join {{ ref('dim_sleeve') }} d
    on d.sleeve_code = f.sleeve_code
