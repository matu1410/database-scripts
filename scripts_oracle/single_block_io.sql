


-- ASH object heatmap for single-block read patterns
--“quais objetos estavam mais envolvidos em leituras single-block (IO aleatório) durante o intervalo?”
DEFINE v_begin_time = "2025-07-24 10:00:00"
DEFINE v_end_time   = "2025-07-24 11:00:00"
COLUMN begin_snap NEW_VALUE b_id
COLUMN end_snap   NEW_VALUE e_id
COL owner FORMAT A20
COL object_name FORMAT A40

WITH s AS (
  SELECT snap_id, begin_interval_time
  FROM   dba_hist_snapshot
  WHERE  begin_interval_time BETWEEN
         TO_DATE('&v_begin_time','YYYY-MM-DD HH24:MI:SS')
     AND TO_DATE('&v_end_time','YYYY-MM-DD HH24:MI:SS')
  ORDER  BY snap_id
)
SELECT MIN(snap_id) begin_snap, MAX(snap_id) end_snap FROM s;

-- Store into substitution vars
SELECT MIN(snap_id) b_id FROM dba_hist_snapshot
 WHERE begin_interval_time >= TO_DATE('&v_begin_time','YYYY-MM-DD HH24:MI:SS');

SELECT MAX(snap_id) e_id FROM dba_hist_snapshot
 WHERE begin_interval_time <= TO_DATE('&v_end_time','YYYY-MM-DD HH24:MI:SS');

SELECT
  NVL(o.owner,'-')        AS owner,
  NVL(o.object_name,'-')  AS object_name,
  NVL(o.object_type,'-')  AS object_type,
  COUNT(*)                AS samples
FROM   dba_hist_active_sess_history ash
LEFT JOIN dba_objects o
       ON o.data_object_id = ash.current_obj#
WHERE  ash.sample_time BETWEEN
       (SELECT begin_interval_time FROM dba_hist_snapshot WHERE snap_id = &b_id AND ROWNUM = 1)
   AND (SELECT end_interval_time   FROM dba_hist_snapshot WHERE snap_id = &e_id AND ROWNUM = 1)
  AND  (ash.event LIKE 'cell single block%'
        OR ash.event LIKE 'db file sequential read%')
GROUP  BY
  NVL(o.owner,'-'),
  NVL(o.object_name,'-'),
  NVL(o.object_type,'-')
ORDER  BY samples DESC
FETCH FIRST 50 ROWS ONLY;


-- Index health
-- Ajuste o filtro de owners se quiser focar só nos schemas do ATG
-- e ajuste o TOP N no FETCH (50 por padrão)

col partition_name for a30
col index_name for a50
WITH ash_top AS (
  SELECT
    o.owner,
    o.object_name            AS index_name,
    NVL(o.subobject_name,'-') AS partition_name,
    COUNT(*)                 AS samples
  FROM   dba_hist_active_sess_history ash
  JOIN   dba_objects o
         ON o.data_object_id = ash.current_obj#
  WHERE  ash.snap_id BETWEEN &b_id AND &e_id
    AND  ash.event = 'cell single block physical read'
    AND  o.object_type LIKE 'INDEX%'
    -- opcional: restringir aos schemas ATG
    AND  o.owner IN ('OC_PRODUCTION','OC_PUBLISHING','OC_INTEGRATION','LRSA','DCSPP')
  GROUP  BY o.owner, o.object_name, o.subobject_name
  ORDER  BY COUNT(*) DESC
  FETCH FIRST 50 ROWS ONLY
)
SELECT
  t.owner,
  t.index_name,
  t.partition_name,
  t.samples,
  ROUND(100 * t.samples / NULLIF(SUM(t.samples) OVER(), 0), 1) AS pct_samples,
  di.index_type,
  /* métricas do índice (partição se existir, senão global) */
  COALESCE(ip.blevel,            di.blevel)            AS blevel,
  COALESCE(ip.leaf_blocks,       di.leaf_blocks)       AS leaf_blocks,
  COALESCE(ip.distinct_keys,     di.distinct_keys)     AS distinct_keys,
  COALESCE(ip.clustering_factor, di.clustering_factor) AS clustering_factor,
  di.compression,
  di.partitioned,
  /* utilitário: quão “espalhado” está (quanto menor, melhor) */
  ROUND(
    COALESCE(ip.clustering_factor, di.clustering_factor)
    / NULLIF(COALESCE(ip.leaf_blocks, di.leaf_blocks), 0),
    2
  ) AS cf_per_leaf
FROM   ash_top t
JOIN   dba_indexes di
       ON di.owner      = t.owner
      AND di.index_name = t.index_name
LEFT JOIN dba_ind_partitions ip
       ON ip.index_owner   = t.owner
      AND ip.index_name    = t.index_name
      AND ip.partition_name= CASE WHEN t.partition_name = '-' THEN NULL ELSE t.partition_name END
ORDER  BY t.samples DESC, t.owner, t.index_name;


--SQLs que mais esperaram por índice (no seu range de snapshots)

-- informe o índice a analisar
VARIABLE v_owner VARCHAR2(128)
VARIABLE v_index VARCHAR2(128)

EXEC :v_owner := 'OC_PUBLISHING';
EXEC :v_index := 'PR_CHLDSKU_SID_IDX ';


SELECT ash.sql_id,
       COUNT(*) AS samples,
       ROUND(100*COUNT(*)/NULLIF(SUM(COUNT(*)) OVER(),0),1) AS pct_idx
FROM   dba_hist_active_sess_history ash
JOIN   dba_objects o ON o.data_object_id = ash.current_obj#
WHERE  ash.snap_id BETWEEN &b_id AND &e_id
  AND  o.owner = :v_owner
  AND  o.object_name = :v_index
  AND  ash.session_type='FOREGROUND'
  AND  (ash.session_state='ON CPU' OR (ash.wait_class<>'Idle' AND ash.session_state='WAITING'))
GROUP  BY ash.sql_id
ORDER  BY samples DESC
FETCH FIRST 20 ROWS ONLY;


--Principais eventos desse índice (confirma single-block, gc, etc.)
SELECT NVL(ash.wait_class, CASE WHEN ash.session_state='ON CPU' THEN 'CPU' END) AS class,
       ash.event,
       COUNT(*) AS samples
FROM   dba_hist_active_sess_history ash
JOIN   dba_objects o ON o.data_object_id = ash.current_obj#
WHERE  ash.snap_id BETWEEN &b_id AND &e_id
  AND  o.owner = :v_owner
  AND  o.object_name = :v_index
  AND  ash.session_type='FOREGROUND'
  AND  (ash.session_state='ON CPU'
       OR (ash.session_state='WAITING' AND ash.wait_class<>'Idle'))
GROUP  BY NVL(ash.wait_class, CASE WHEN ash.session_state='ON CPU' THEN 'CPU' END), ash.event
ORDER  BY samples DESC
FETCH FIRST 20 ROWS ONLY;
