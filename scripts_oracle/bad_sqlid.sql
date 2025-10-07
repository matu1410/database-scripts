-- Params
-- bad sqlids in gv$sql
DEF topn=20
DEF min_execs=5

SET LINES 220 PAGES 100
COL sql_id FOR a13
COL avg_sec FOR 999,999,990.000
COL total_sec FOR 999,999,990.0
COL execs FOR 999,999,990
COL plan_hash_value FOR 9999999999
COL parsing_schema FOR a20
COL module FOR a25

WITH agg AS (
  SELECT sql_id,
         MAX(plan_hash_value) KEEP (DENSE_RANK LAST ORDER BY elapsed_time) plan_hash_value,
         SUM(executions) execs,
         SUM(elapsed_time) ela_us,
         SUM(rows_processed) rows_proc,
         MIN(parsing_schema_name) parsing_schema,
         MIN(module) module
  FROM   gv$sql
  GROUP  BY sql_id
)
SELECT *
FROM (
  SELECT a.sql_id,
         a.plan_hash_value,
         a.execs,
         ROUND(a.ela_us/1e6,1)          AS total_sec,
         ROUND((a.ela_us/1e6)/NULLIF(a.execs,0),3) AS avg_sec,
         a.parsing_schema,
         a.module
  FROM   agg a
  WHERE  a.execs >= &min_execs
  ORDER  BY avg_sec DESC
)
WHERE ROWNUM <= &topn;
 
--last hours in awr
DEF hours=6
DEF topn=20
DEF min_execs=5

SET LINES 220 PAGES 100
COL sql_id FOR a13
COL avg_sec FOR 999,999,990.000
COL total_sec FOR 999,999,990.0
COL execs FOR 999,999,990
COL plan_hash_value FOR 9999999999

WITH r AS (
  SELECT st.sql_id,
         st.plan_hash_value,
         SUM(st.elapsed_time_delta) ela_us,
         SUM(st.executions_delta)   execs
  FROM   dba_hist_snapshot sn
  JOIN   dba_hist_sqlstat  st
         ON st.dbid = sn.dbid
        AND st.instance_number = sn.instance_number
        AND st.snap_id = sn.snap_id
  WHERE  sn.begin_interval_time >= SYSDATE - (&hours/24)
  GROUP  BY st.sql_id, st.plan_hash_value
),
g AS (
  -- agrega por SQL_ID (somando todos os plans) e pega o plan com maior tempo total
  SELECT sql_id,
         SUM(ela_us) ela_us,
         SUM(execs)  execs,
         MAX(plan_hash_value) KEEP (DENSE_RANK LAST ORDER BY ela_us) plan_hash_value
  FROM   r
  GROUP  BY sql_id
)
SELECT *
FROM (
  SELECT g.sql_id,
         g.plan_hash_value,
         g.execs,
         ROUND(g.ela_us/1e6,1)                     AS total_sec,
         ROUND((g.ela_us/1e6)/NULLIF(g.execs,0),3) AS avg_sec
  FROM   g
  WHERE  g.execs >= &min_execs
  ORDER  BY avg_sec DESC
)
WHERE ROWNUM <= &topn;

-- last minutes in ash 
DEF minutes=15
DEF topn=20

SET LINES 200 PAGES 100
COL sql_id FOR a13
COL samples FOR 999,999,990
COL active_min FOR 999,999,990.0

SELECT *
FROM (
  SELECT ash.sql_id,
         COUNT(*) AS samples,
         ROUND(COUNT(*)/60,1) AS active_min,
         SUM(CASE WHEN session_state='ON CPU' THEN 1 ELSE 0 END) AS on_cpu_samples,
         SUM(CASE WHEN session_state='WAITING' AND wait_class <> 'Idle' THEN 1 ELSE 0 END) AS waiting_samples
  FROM   gv$active_session_history ash
  WHERE  ash.sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&minutes,'MINUTE')
  GROUP  BY ash.sql_id
  ORDER  BY samples DESC
)
WHERE ROWNUM <= &topn;

