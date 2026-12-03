
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    

with all_values as (

    select
        flow_type as value_field,
        count(*) as n_records

    from PENSION_DB.ANALYTICS.stg_cash_flows
    group by flow_type

)

select *
from all_values
where value_field not in (
    'CONTRIBUTION','BENEFIT_PAYMENT'
)



  
  
      
    ) dbt_internal_test