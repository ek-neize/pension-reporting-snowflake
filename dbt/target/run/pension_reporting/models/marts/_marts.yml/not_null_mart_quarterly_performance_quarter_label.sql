
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select quarter_label
from PENSION_DB.ANALYTICS.mart_quarterly_performance
where quarter_label is null



  
  
      
    ) dbt_internal_test