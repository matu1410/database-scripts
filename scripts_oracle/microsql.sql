-- Top micro-SQLs in the window by total buffer gets and CPU
-- Tune thresholds via &max_avg_ms and &min_execs
DEFINE v_begin_time = "2025-07-24 10:00:00"
DEFINE v_end_time   = "2025-07-24 11:00:00"
DEFINE max_avg_ms = 5
DEFINE min_execs  = 10000
COLUMN begin_snap NEW_VALUE b_id
COLUMN end_snap   NEW_VALUE e_id
COL module FORMAT A30
COL sql_id FORMAT A13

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


WITH win AS (
  SELECT * FROM dba_hist_sqlstat
  WHERE snap_id BETWEEN &b_id AND &e_id
),
agg AS (
  SELECT sql_id,
         SUM(executions_delta)                 execs,
         SUM(elapsed_time_delta)/1e3          ela_ms,      -- micro -> ms
         SUM(cpu_time_delta)/1e6              cpu_s,       -- micro -> s
         SUM(buffer_gets_delta)               gets,
         SUM(rows_processed_delta)            rows_proc,
         SUM(DISK_READS_DELTA)                disk_r
  FROM   win
  GROUP  BY sql_id
),
f AS (
  SELECT a.*,
         CASE WHEN execs>0 THEN ela_ms/execs ELSE NULL END avg_ms_per_exec,
         CASE WHEN execs>0 THEN gets/execs   ELSE NULL END gets_per_exec
  FROM   agg a
)
SELECT /*+ qb_name(top_micro) */
       f.sql_id,
       NVL((SELECT MAX(module) KEEP (DENSE_RANK LAST ORDER BY snap_id)
            FROM dba_hist_sqlstat WHERE sql_id=f.sql_id
              AND snap_id BETWEEN &b_id AND &e_id),'?') AS module,
       f.execs,
       ROUND(f.avg_ms_per_exec,3)  avg_ms,
       ROUND(f.gets_per_exec,1)    gets_per_exec,
       ROUND(f.cpu_s,1)            cpu_s,
       f.gets                      total_gets
FROM   f
WHERE  f.execs >= &min_execs
  AND  NVL(f.avg_ms_per_exec,1e9) <= &max_avg_ms
ORDER  BY total_gets DESC, cpu_s DESC
FETCH FIRST 100 ROWS ONLY;
