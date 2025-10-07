DEFINE v_begin_time = "2025-07-24 10:00:00"
DEFINE v_end_time   = "2025-07-24 11:00:00"

COLUMN begin_snap NEW_VALUE b_id
COLUMN end_snap   NEW_VALUE e_id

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

-- 3) Keep a lightweight “before” pack (AAS / waits / CPU)
SPOOL before_baseline.txt
WITH tm AS (
  SELECT tm.dbid, tm.instance_number, tm.snap_id,
         tm.value AS db_time_us
  FROM   dba_hist_sys_time_model tm
  WHERE  tm.stat_name = 'DB time'
),
delta AS (
  SELECT dbid, instance_number, snap_id,
         (db_time_us - LAG(db_time_us)
                        OVER (PARTITION BY dbid, instance_number ORDER BY snap_id)) AS db_time_delta_us
  FROM   tm
),
secs AS (
  SELECT sn.dbid, sn.instance_number, sn.snap_id,
         ( EXTRACT(DAY    FROM (sn.end_interval_time - sn.begin_interval_time)) * 86400
         + EXTRACT(HOUR   FROM (sn.end_interval_time - sn.begin_interval_time)) * 3600
         + EXTRACT(MINUTE FROM (sn.end_interval_time - sn.begin_interval_time)) * 60
         + EXTRACT(SECOND FROM (sn.end_interval_time - sn.begin_interval_time)) ) AS seconds_in_snap
  FROM   dba_hist_snapshot sn
)
SELECT 'AAS (DB time / sec)' AS metric,
       ROUND( (SUM(d.db_time_delta_us)/1e6) / SUM(s.seconds_in_snap), 1) AS val
FROM   delta d
JOIN   secs  s
  ON   s.dbid = d.dbid
 AND  s.instance_number = d.instance_number
 AND  s.snap_id = d.snap_id
WHERE  s.snap_id BETWEEN &b_id AND &e_id;


WITH ev AS (
  SELECT
    e.dbid,
    e.instance_number,
    e.snap_id,
    e.wait_class,
    e.time_waited_micro
  FROM dba_hist_system_event e
  WHERE e.wait_class <> 'Idle'
),
delta AS (
  SELECT
    dbid,
    instance_number,
    snap_id,
    wait_class,
    time_waited_micro
      - LAG(time_waited_micro) OVER (
          PARTITION BY dbid, instance_number, wait_class
          ORDER BY snap_id
        ) AS waited_micro_delta
  FROM ev
)
SELECT
  d.instance_number,
  d.wait_class,
  ROUND(SUM(d.waited_micro_delta)/1e6,1) AS seconds
FROM delta d
JOIN dba_hist_snapshot s
  ON s.dbid = d.dbid
 AND s.instance_number = d.instance_number
 AND s.snap_id = d.snap_id
WHERE s.snap_id BETWEEN &b_id AND &e_id
GROUP BY d.instance_number, d.wait_class
ORDER BY d.instance_number, seconds DESC;


SPOOL OFF
