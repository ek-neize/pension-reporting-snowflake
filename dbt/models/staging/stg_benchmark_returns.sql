-- One row per index per day: the index's daily return as a decimal
select
    return_date,
    upper(trim(index_code)) as index_code,
    daily_return,
    _source_file,
    _loaded_at
from {{ source('raw', 'benchmark_returns') }}
