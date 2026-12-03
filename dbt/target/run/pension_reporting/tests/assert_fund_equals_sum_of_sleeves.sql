
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  -- Fails if the fund's daily ending value differs from the sum of its sleeves
-- by more than one cent. The "total equals the sum of its parts" check.
select f.valuation_date, f.mv_end_cad, s.sleeve_total
from PENSION_DB.ANALYTICS.fct_fund_daily f
join (
    select valuation_date, sum(mv_end_cad) as sleeve_total
    from PENSION_DB.ANALYTICS.fct_sleeve_daily
    group by valuation_date
) s on s.valuation_date = f.valuation_date
where abs(f.mv_end_cad - s.sleeve_total) > 0.01
  
  
      
    ) dbt_internal_test