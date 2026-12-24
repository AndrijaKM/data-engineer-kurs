SELECT courier_id AS sluzba_key,
 naziv, 
 obecano_vreme_min,
 round(obecano_vreme_min / 60, 1) AS obecano_vreme_h
FROM {{ ref('refined_kurirske_sluzbe')}}