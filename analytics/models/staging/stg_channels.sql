{{ config(materialized='view') }}

select
    channel_code,
    channel_name,
    status as channel_status
from {{ source('raw', 'channels') }}
