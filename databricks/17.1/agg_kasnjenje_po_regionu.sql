{{ config(materialized='view') }}

SELECT coalesce(z.region, 'Nepoznat') AS region,
       count(*) AS broj_dostava,
       round(100 * avg(f.kasni), 1) AS procenat_kasnih,

       sum(CASE WHEN f.payment_type = '1'
           THEN 1 ELSE 0 END) AS placanje_1,

       sum(CASE WHEN f.payment_type = '2'
           THEN 1 ELSE 0 END) AS placanje_2,

       sum(CASE WHEN f.payment_type = '3'
           THEN 1 ELSE 0 END) AS placanje_3,

       sum(CASE WHEN f.trajanje_min > 60
           THEN 1 ELSE 0 END) AS duze_od_60_min,

       round(avg(f.trajanje_min) / 60, 1)
           AS prosek_trajanja_h

FROM {{ ref('fact_dostave') }} f
LEFT JOIN {{ ref('dim_zona') }} z
    ON f.pickup_zona_key = z.zona_key

GROUP BY coalesce(z.region, 'Nepoznat')