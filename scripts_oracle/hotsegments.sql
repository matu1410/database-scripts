DEFINE v_begin_time = "2025-07-24 14:00:00"
DEFINE v_end_time   = "2025-07-24 15:00:00"
COL instance_number FORMAT 999
COL owner        FORMAT A20
COL object_name  FORMAT A40
COL stat_name    FORMAT A24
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

WITH seg AS (
  SELECT
    st.dbid, st.con_dbid,
    st.instance_number,
    st.ts#, st.obj#, st.dataobj#,
    st.itl_waits_delta,
    st.buffer_busy_waits_delta,
    st.row_lock_waits_delta
  FROM dba_hist_seg_stat st
  JOIN dba_hist_snapshot sn
    ON sn.dbid = st.dbid
   AND sn.instance_number = st.instance_number
   AND sn.snap_id = st.snap_id
  WHERE sn.snap_id BETWEEN &b_id AND &e_id
),
u AS (
  SELECT dbid, con_dbid, instance_number, ts#, obj#, dataobj#, 'ITL waits'         stat_name, itl_waits_delta         value_delta FROM seg
  UNION ALL
  SELECT dbid, con_dbid, instance_number, ts#, obj#, dataobj#, 'buffer busy waits' stat_name, buffer_busy_waits_delta value_delta FROM seg
  UNION ALL
  SELECT dbid, con_dbid, instance_number, ts#, obj#, dataobj#, 'row lock waits'    stat_name, row_lock_waits_delta    value_delta FROM seg
)
SELECT
  u.instance_number,
  o.owner,
  o.object_name,
  NVL(o.subobject_name,'-') AS subobject,
  u.stat_name,
  ROUND(SUM(GREATEST(NVL(u.value_delta,0),0))) AS value_delta
FROM u
JOIN dba_hist_seg_stat_obj o
  ON  o.dbid     = u.dbid
 AND o.ts#       = u.ts#
 And o.obj#      = u.obj#
 And o.dataobj#  = u.dataobj#
 And NVL(o.con_dbid, u.dbid) = NVL(u.con_dbid, u.dbid)
-- WHERE o.owner IN ('OC_PRODUCTION','OC_PUBLISHING','OC_INTEGRATION','LRSA','DCSPP')
GROUP BY u.instance_number, o.owner, o.object_name, NVL(o.subobject_name,'-'), u.stat_name
HAVING   SUM(GREATEST(NVL(u.value_delta,0),0)) > 0
ORDER BY u.instance_number, value_delta DESC
FETCH FIRST 50 ROWS ONLY;
