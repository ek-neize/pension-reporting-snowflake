-- Dimension: descriptive facts about each sleeve
select
    sleeve_code,
    sleeve_name,
    benchmark_index_code,
    policy_weight
from PENSION_DB.ANALYTICS.stg_sleeves