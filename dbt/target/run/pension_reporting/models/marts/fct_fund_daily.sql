
  
    

create or replace transient table PENSION_DB.ANALYTICS.fct_fund_daily
    
    
    
    
    

    as (-- Fact: one row per business day for the total fund.
-- Fund return = total ending value / total invested base - 1,
-- which equals the sleeve returns weighted by each sleeve's invested base.
select
    valuation_date,
    sum(mv_start_cad)      as mv_start_cad,
    sum(cash_flow_cad)     as cash_flow_cad,
    sum(invested_base_cad) as invested_base_cad,
    sum(mv_end_cad)        as mv_end_cad,
    sum(mv_end_cad)::double / sum(invested_base_cad)::double - 1 as daily_return
from PENSION_DB.ANALYTICS.fct_sleeve_daily
group by valuation_date
    )
;


  