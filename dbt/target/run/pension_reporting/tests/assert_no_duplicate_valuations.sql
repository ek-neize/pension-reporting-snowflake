
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  -- Fails if any sleeve has more than one valuation for the same day.
-- A test passes when it returns zero rows.
select valuation_date, sleeve_code, count(*) as row_count
from PENSION_DB.ANALYTICS.stg_valuations
group by valuation_date, sleeve_code
having count(*) > 1
  
  
      
    ) dbt_internal_test