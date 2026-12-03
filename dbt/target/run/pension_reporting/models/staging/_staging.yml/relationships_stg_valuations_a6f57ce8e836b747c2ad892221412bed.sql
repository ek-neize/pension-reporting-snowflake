
    
    select
      count(*) as failures,
      count(*) != 0 as should_warn,
      count(*) != 0 as should_error
    from (
      
    
  
    
    

with child as (
    select sleeve_code as from_field
    from PENSION_DB.ANALYTICS.stg_valuations
    where sleeve_code is not null
),

parent as (
    select sleeve_code as to_field
    from PENSION_DB.ANALYTICS.stg_sleeves
)

select
    from_field

from child
left join parent
    on child.from_field = parent.to_field

where parent.to_field is null



  
  
      
    ) dbt_internal_test