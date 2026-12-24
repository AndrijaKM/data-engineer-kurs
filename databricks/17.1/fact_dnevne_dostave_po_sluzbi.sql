{{ config(
    materialized='incremental',
    unique_key=['datum_key', 'sluzba_key']
) }}

select datum_key,
       sluzba_key,
       count(*) as broj_dostava,
       sum(kasni) as broj_kasnih,
       round(sum(order_value), 2) as ukupna_vrednost,
       round(avg(trajanje_min) / 60, 1) as prosek_trajanja_h
from {{ ref('fact_dostave') }}
{% if is_incremental() %}

WHERE datum_key >= (select max(datum_key) from {{ this }})

{% endif %}

group by datum_key, sluzba_key