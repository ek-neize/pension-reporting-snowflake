
  create or replace   view PENSION_DB.ANALYTICS.stg_cash_flows
  
  
  
  
  as (
    -- One row per cash flow: contributions are positive, benefit payments negative
select
    flow_date,
    upper(trim(sleeve_code)) as sleeve_code,
    upper(trim(flow_type))   as flow_type,
    amount_cad,
    _source_file,
    _loaded_at
from PENSION_DB.RAW.cash_flows
  );

