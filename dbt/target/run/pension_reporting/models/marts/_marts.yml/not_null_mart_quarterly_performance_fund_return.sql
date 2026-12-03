
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select fund_return
from PENSION_DB.ANALYTICS.mart_quarterly_performance
where fund_return is null



  
  
      
    ) dbt_internal_test