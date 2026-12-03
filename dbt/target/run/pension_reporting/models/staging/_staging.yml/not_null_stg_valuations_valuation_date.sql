
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select valuation_date
from PENSION_DB.ANALYTICS.stg_valuations
where valuation_date is null



  
  
      
    ) dbt_internal_test