
  
    

create or replace transient table PENSION_DB.ANALYTICS.fct_sleeve_daily
    
    
    
    
    

    as (-- Fact: one row per sleeve per business day.
-- Daily return assumes cash flows arrive at the START of the day:
--   r = MV_end / (MV_start + cash_flow) - 1
with valuations as (
    select
        valuation_date,
        sleeve_code,
        market_value_cad as mv_end_cad,
        lag(market_value_cad) over (
            partition by sleeve_code order by valuation_date
        ) as mv_start_cad                    -- yesterday's close
    from PENSION_DB.ANALYTICS.stg_valuations
),

daily_flows as (
    select flow_date, sleeve_code, sum(amount_cad) as cash_flow_cad
    from PENSION_DB.ANALYTICS.stg_cash_flows
    group by flow_date, sleeve_code
)

select
    v.valuation_date,
    v.sleeve_code,
    v.mv_start_cad,
    coalesce(f.cash_flow_cad, 0)                  as cash_flow_cad,
    v.mv_start_cad + coalesce(f.cash_flow_cad, 0) as invested_base_cad,
    v.mv_end_cad,
    v.mv_end_cad::double
        / (v.mv_start_cad + coalesce(f.cash_flow_cad, 0))::double - 1
                                                  as daily_return
from valuations v
left join daily_flows f
    on  f.flow_date   = v.valuation_date
    and f.sleeve_code = v.sleeve_code
where v.mv_start_cad is not null                  -- the opening day has no return
    )
;


  