-- Top 10 SQLs por samples de espera (WAITING & não-Idle)
DEFINE v_begin_time = "2025-07-24 10:00:00"
DEFINE v_end_time   = "2025-07-24 11:00:00"
COLUMN begin_snap NEW_VALUE b_id
COLUMN end_snap   NEW_VALUE e_id
COL rn        FORMAT 99
COL sql_id    FORMAT A13
COL module    FORMAT A30
COL wait_s    FORMAT 9999990
COL pct_waits FORMAT 990.0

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


--Top 10 SQLs por espera no cluster + resumo de classes (inclui CPU)
COL rn         FORMAT 99
COL sql_id     FORMAT A13
COL module     FORMAT A28
COL wait_smp   FORMAT 9999990
COL cpu_pct    FORMAT 990.0
COL cls_pct    FORMAT 990.0
COL io_pct     FORMAT 990.0
COL con_pct    FORMAT 990.0

WITH ash AS (
  SELECT sql_id, instance_number, session_state, wait_class
  FROM   dba_hist_active_sess_history
  WHERE  snap_id BETWEEN &b_id AND &e_id
    AND  session_type = 'FOREGROUND'
    AND  sql_id IS NOT NULL
),
waits AS (  -- só esperas não-idle para rankear
  SELECT sql_id, COUNT(*) AS wait_samples
  FROM   ash
  WHERE  session_state = 'WAITING' AND wait_class <> 'Idle'
  GROUP  BY sql_id
),
top10 AS (
  SELECT sql_id
  FROM   waits
  ORDER  BY wait_samples DESC
  FETCH FIRST 10 ROWS ONLY
),
mods AS (  -- módulo dominante (heurística por execuções no período)
  SELECT sql_id,
         MAX(module) KEEP (DENSE_RANK FIRST ORDER BY cnt DESC) AS module
  FROM (
    SELECT sql_id, NVL(module,'-') module, SUM(executions_delta) cnt
    FROM   dba_hist_sqlstat
    WHERE  snap_id BETWEEN &b_id AND &e_id
    GROUP  BY sql_id, NVL(module,'-')
  )
  GROUP BY sql_id
),
sum_cls AS (
  SELECT a.sql_id,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class<>'Idle' THEN 1 ELSE 0 END) AS wait_smp,
         SUM(CASE WHEN a.session_state='ON CPU' THEN 1 ELSE 0 END)                           AS cpu_smp,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class='Cluster'   THEN 1 ELSE 0 END) AS cls_smp,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class='User I/O'  THEN 1 ELSE 0 END) AS io_smp,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class='Concurrency' THEN 1 ELSE 0 END) AS con_smp
  FROM   ash a
  JOIN   top10 t ON t.sql_id = a.sql_id
  GROUP  BY a.sql_id
)
SELECT
  ROW_NUMBER() OVER (ORDER BY s.wait_smp DESC) AS rn,
  s.sql_id,
  NVL(m.module,'-') AS module,
  s.wait_smp                                         AS wait_smp,
  ROUND(100 * s.cpu_smp / NULLIF(s.wait_smp + s.cpu_smp,0),1) AS cpu_pct,
  ROUND(100 * s.cls_smp / NULLIF(s.wait_smp,0),1)             AS cls_pct,  -- Cluster (gc*)
  ROUND(100 * s.io_smp  / NULLIF(s.wait_smp,0),1)             AS io_pct,   -- User I/O
  ROUND(100 * s.con_smp / NULLIF(s.wait_smp,0),1)             AS con_pct   -- Concurrency
FROM   sum_cls s
LEFT   JOIN mods m ON m.sql_id = s.sql_id
ORDER  BY rn;


--Mesmos Top 10 com quebra por instância (onde dói no RAC)

COL sql_id   FORMAT A13
COL inst     FORMAT 99
COL smp      FORMAT 9999990
COL cpu_p    FORMAT 990.0
COL cls_p    FORMAT 990.0
COL io_p     FORMAT 990.0
COL con_p    FORMAT 990.0

WITH ash AS (
  SELECT sql_id, instance_number, session_state, wait_class
  FROM   dba_hist_active_sess_history
  WHERE  snap_id BETWEEN &b_id AND &e_id
    AND  session_type = 'FOREGROUND'
    AND  sql_id IS NOT NULL
),
top10 AS (
  SELECT sql_id
  FROM   ash
  WHERE  session_state='WAITING' AND wait_class<>'Idle'
  GROUP  BY sql_id
  ORDER  BY COUNT(*) DESC
  FETCH FIRST 10 ROWS ONLY
),
inst_sum AS (
  SELECT a.sql_id, a.instance_number,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class<>'Idle' THEN 1 ELSE 0 END) AS wait_smp,
         SUM(CASE WHEN a.session_state='ON CPU' THEN 1 ELSE 0 END)                           AS cpu_smp,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class='Cluster'    THEN 1 ELSE 0 END) AS cls_smp,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class='User I/O'   THEN 1 ELSE 0 END) AS io_smp,
         SUM(CASE WHEN a.session_state='WAITING' AND a.wait_class='Concurrency' THEN 1 ELSE 0 END) AS con_smp
  FROM   ash a
  JOIN   top10 t ON t.sql_id = a.sql_id
  GROUP  BY a.sql_id, a.instance_number
)
SELECT
  i.sql_id,
  i.instance_number AS inst,
  i.wait_smp        AS smp,
  ROUND(100 * i.cpu_smp / NULLIF(i.wait_smp + i.cpu_smp,0),1) AS cpu_p,
  ROUND(100 * i.cls_smp / NULLIF(i.wait_smp,0),1)             AS cls_p,
  ROUND(100 * i.io_smp  / NULLIF(i.wait_smp,0),1)             AS io_p,
  ROUND(100 * i.con_smp / NULLIF(i.wait_smp,0),1)             AS con_p
FROM   inst_sum i
ORDER  BY i.sql_id, i.wait_smp DESC;

--Top eventos Cluster (gc*) por SQL (Top 10)

COL sql_id FORMAT A13
COL event  FORMAT A40
COL smp    FORMAT 9999990
WITH base AS (
  SELECT a.sql_id, a.event, COUNT(*) smp
  FROM   dba_hist_active_sess_history a
  WHERE  a.snap_id BETWEEN &b_id AND &e_id
    AND  a.session_type='FOREGROUND'
    AND  a.session_state='WAITING'
    AND  a.wait_class='Cluster'
    AND  a.sql_id IS NOT NULL
  GROUP  BY a.sql_id, a.event
),
top10 AS (
  SELECT sql_id
  FROM   dba_hist_active_sess_history
  WHERE  snap_id BETWEEN &b_id AND &e_id
    AND  session_type='FOREGROUND'
    AND  session_state='WAITING'
    AND  wait_class='Cluster'
    AND  sql_id IS NOT NULL
  GROUP  BY sql_id
  ORDER  BY COUNT(*) DESC
  FETCH FIRST 10 ROWS ONLY
)
SELECT b.sql_id, b.event, b.smp
FROM   base b
JOIN   top10 t ON t.sql_id = b.sql_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY b.sql_id ORDER BY b.smp DESC) <= 3
ORDER  BY b.sql_id, b.smp DESC;

--Eventos por SQL e por instância (vê se um nó sofre mais):

SELECT instance_number, event, COUNT(*) samples
FROM   dba_hist_active_sess_history
WHERE  snap_id BETWEEN &b_id AND &e_id
  AND  session_type='FOREGROUND'
  AND  sql_id = '&SQLID'
  AND  session_state='WAITING' AND wait_class<>'Idle'
GROUP  BY instance_number, event
ORDER  BY samples DESC;


--Objeto “quente” por SQL (mapeia current_obj#):

SELECT NVL(o.owner,'-') owner, NVL(o.object_name,'-') object_name,
       NVL(o.object_type,'-') object_type, COUNT(*) samples
FROM   dba_hist_active_sess_history ash
LEFT JOIN dba_objects o ON o.data_object_id = ash.current_obj#
WHERE  ash.snap_id BETWEEN &b_id AND &e_id
  AND  ash.session_type='FOREGROUND'
  AND  ash.sql_id='&SQLID'
  AND  (ash.session_state='ON CPU'
       OR (ash.session_state='WAITING' AND ash.wait_class<>'Idle'))
GROUP  BY NVL(o.owner,'-'), NVL(o.object_name,'-'), NVL(o.object_type,'-')
ORDER  BY samples DESC
FETCH FIRST 10 ROWS ONLY;


-- Plano do SQL no período (ver se há FTS / index range pesado):
SELECT plan_hash_value, operation, options, object_owner, object_name, id, parent_id
FROM   dba_hist_sql_plan
WHERE  sql_id='&SQLID'
ORDER  BY plan_hash_value, id;

