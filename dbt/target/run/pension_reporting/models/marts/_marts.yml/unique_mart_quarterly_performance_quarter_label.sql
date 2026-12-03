
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    

select
    quarter_label as unique_field,
    count(*) as n_records

from PENSION_DB.ANALYTICS.mart_quarterly_performance
where quarter_label is not null
group by quarter_label
having count(*) > 1



  
  
      
    ) dbt_internal_test