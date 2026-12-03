-- One row per cash flow: contributions are positive, benefit payments negative
select
    flow_date,
    upper(trim(sleeve_code)) as sleeve_code,
    upper(trim(flow_type))   as flow_type,
    amount_cad,
    _source_file,
    _loaded_at
from {{ source('raw', 'cash_flows') }}
