
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select market_value_cad
from PENSION_DB.ANALYTICS.stg_valuations
where market_value_cad is null



  
  
      
    ) dbt_internal_test