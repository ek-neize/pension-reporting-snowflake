
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    

select
    sleeve_code as unique_field,
    count(*) as n_records

from PENSION_DB.ANALYTICS.stg_sleeves
where sleeve_code is not null
group by sleeve_code
having count(*) > 1



  
  
      
    ) dbt_internal_test