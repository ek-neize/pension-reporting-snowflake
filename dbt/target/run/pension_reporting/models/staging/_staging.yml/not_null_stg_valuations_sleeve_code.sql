
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select sleeve_code
from PENSION_DB.ANALYTICS.stg_valuations
where sleeve_code is null



  
  
      
    ) dbt_internal_test