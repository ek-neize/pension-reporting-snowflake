
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    



select policy_weight
from PENSION_DB.ANALYTICS.stg_sleeves
where policy_weight is null



  
  
      
    ) dbt_internal_test