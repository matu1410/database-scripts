-- Parâmetros:
--   &b_id / &e_id  = snapshots do intervalo
--   Ajuste a lista de owners conforme seu ambiente ATG
DEFINE v_begin_time = "2025-07-24 10:00:00"
DEFINE v_end_time   = "2025-07-24 11:00:00"
COLUMN begin_snap NEW_VALUE b_id
COLUMN end_snap   NEW_VALUE e_id
COL object_owner FORMAT A20
COL object_name  FORMAT A40
COL sql_id       FORMAT A13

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


WITH in_window AS (
  SELECT DISTINCT sql_id, plan_hash_value
  FROM   dba_hist_sqlstat
  WHERE  snap_id BETWEEN &b_id AND &e_id
),
fts AS (
  SELECT p.object_owner, p.object_name, p.sql_id, p.plan_hash_value
  FROM   dba_hist_sql_plan p
  JOIN   in_window w
    ON   w.sql_id = p.sql_id
   AND   w.plan_hash_value = p.plan_hash_value
  WHERE  p.object_owner IN ('DCS','DCSPP','LRSA','OC_PRODUCTION','OC_PUBLISHING','OC_INTEGRATION') -- ajuste
    AND  p.operation = 'TABLE ACCESS'
    AND  p.options   = 'FULL'
)
SELECT object_owner, object_name, sql_id, COUNT(*) occurrences_in_plan
FROM   fts
GROUP  BY object_owner, object_name, sql_id
ORDER  BY occurrences_in_plan DESC, object_owner, object_name, sql_id;
