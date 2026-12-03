
    
    

select
    sleeve_code as unique_field,
    count(*) as n_records

from PENSION_DB.ANALYTICS.stg_sleeves
where sleeve_code is not null
group by sleeve_code
having count(*) > 1


