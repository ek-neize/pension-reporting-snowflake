
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select benchmark_return
from PENSION_DB.ANALYTICS.mart_quarterly_performance
where benchmark_return is null



  
  
      
    ) dbt_internal_test