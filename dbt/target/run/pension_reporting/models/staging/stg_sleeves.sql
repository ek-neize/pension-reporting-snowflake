
  create or replace   view PENSION_DB.ANALYTICS.stg_sleeves
  
  
  
  
  as (
    -- One row per sleeve: its benchmark index and policy weight
select
    upper(trim(sleeve_code))          as sleeve_code,
    sleeve_name,
    upper(trim(benchmark_index_code)) as benchmark_index_code,
    policy_weight
from PENSION_DB.RAW.sleeves
  );

