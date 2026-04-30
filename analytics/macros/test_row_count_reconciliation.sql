{# 
  Reconciliation macro: returns rows when source and target row counts diverge
  by more than a tolerance percentage. Used by singular tests in tests/.
#}

{% macro test_row_count_reconciliation(source_relation, target_relation, tolerance_pct=0.0) %}

    with src as (
        select count(*) as src_count from {{ source_relation }}
    ),
    tgt as (
        select count(*) as tgt_count from {{ target_relation }}
    )
    select
        src.src_count,
        tgt.tgt_count,
        abs(src.src_count - tgt.tgt_count) as drift,
        case when src.src_count > 0
             then 100.0 * abs(src.src_count - tgt.tgt_count)::numeric / src.src_count::numeric
             else 0 end as drift_pct
    from src cross join tgt
    where (case when src.src_count > 0
                then 100.0 * abs(src.src_count - tgt.tgt_count)::numeric / src.src_count::numeric
                else 0 end) > {{ tolerance_pct }}

{% endmacro %}
