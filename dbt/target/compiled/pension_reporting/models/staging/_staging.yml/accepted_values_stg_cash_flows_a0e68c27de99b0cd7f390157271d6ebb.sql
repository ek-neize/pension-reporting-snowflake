
    
    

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


