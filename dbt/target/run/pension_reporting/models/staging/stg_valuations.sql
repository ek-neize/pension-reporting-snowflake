
  create or replace   view PENSION_DB.ANALYTICS.stg_valuations
  
  
  
  
  as (
    -- One row per sleeve per day: market value at the close, in CAD
select
    valuation_date,
    upper(trim(sleeve_code)) as sleeve_code,
    market_value_cad,
    _source_file,
    _loaded_at
from PENSION_DB.RAW.valuations
  );

