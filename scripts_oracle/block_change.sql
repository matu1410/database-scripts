-- Mudanças em blocos (INSERT/UPDATE/DELETE) ≈ *DB_BLOCK_CHANGES_DELTA*.
--1) Top tabelas por DML (mudanças em blocos)
DEFINE v_begin_time = "2025-07-24 10:00:00"
DEFINE v_end_time   = "2025-07-24 20:00:00"

COL owner FORMAT A20
COL table_name FORMAT A40
COL partition_name FORMAT A24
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

WITH s AS (
  SELECT st.dbid, st.con_dbid, st.instance_number,
         st.ts#, st.obj#, st.dataobj#,
         st.db_block_changes_delta AS dml_delta
  FROM   dba_hist_seg_stat st
  JOIN   dba_hist_snapshot sn
    ON   sn.dbid = st.dbid
   AND   sn.instance_number = st.instance_number
   AND   sn.snap_id = st.snap_id
  WHERE  sn.snap_id BETWEEN &b_id AND &e_id
),
t AS (
  SELECT o.owner, o.object_name AS table_name, NVL(o.subobject_name,'-') AS partition_name,
         s.instance_number, s.dml_delta
  FROM   s
  JOIN   dba_hist_seg_stat_obj o
    ON   o.dbid = s.dbid AND o.ts# = s.ts# AND o.obj# = s.obj# AND o.dataobj# = s.dataobj#
   AND   NVL(o.con_dbid, s.dbid) = NVL(s.con_dbid, s.dbid)
  WHERE  o.object_type IN ('TABLE','TABLE PARTITION')
)
SELECT owner, table_name, partition_name,
       SUM(dml_delta) AS dml_changes
FROM   t
GROUP  BY owner, table_name, partition_name
HAVING SUM(dml_delta) > 0
ORDER  BY dml_changes DESC
FETCH FIRST 50 ROWS ONLY;

--2)  Top tabelas por FULL SCANS

WITH s AS (
  SELECT st.dbid, st.con_dbid, st.ts#, st.obj#, st.dataobj#,
         st.table_scans_delta AS scans
  FROM   dba_hist_seg_stat st
  JOIN   dba_hist_snapshot sn
    ON   sn.dbid = st.dbid AND sn.instance_number = st.instance_number AND sn.snap_id = st.snap_id
  WHERE  sn.snap_id BETWEEN &b_id AND &e_id
),
t AS (
  SELECT o.owner, o.object_name AS table_name, NVL(o.subobject_name,'-') AS partition_name, s.scans
  FROM   s
  JOIN   dba_hist_seg_stat_obj o
    ON   o.dbid = s.dbid AND o.ts# = s.ts# AND o.obj# = s.obj# AND o.dataobj# = s.dataobj#
   AND   NVL(o.con_dbid, s.dbid) = NVL(s.con_dbid, s.dbid)
  WHERE  o.object_type IN ('TABLE','TABLE PARTITION')
)
SELECT owner, table_name, partition_name, SUM(scans) AS table_scans
FROM   t
GROUP  BY owner, table_name, partition_name
HAVING SUM(scans) > 0
ORDER  BY table_scans DESC
FETCH FIRST 50 ROWS ONLY;

--3) Top índices por leituras lógicas (quem mais foi acessado)

WITH s AS (
  SELECT st.dbid, st.con_dbid, st.ts#, st.obj#, st.dataobj#,
         st.logical_reads_delta AS lreads
  FROM   dba_hist_seg_stat st
  JOIN   dba_hist_snapshot sn
    ON   sn.dbid = st.dbid AND sn.instance_number = st.instance_number AND sn.snap_id = st.snap_id
  WHERE  sn.snap_id BETWEEN &b_id AND &e_id
),
i AS (
  SELECT o.owner, o.object_name AS index_name, NVL(o.subobject_name,'-') AS partition_name, s.lreads
  FROM   s
  JOIN   dba_hist_seg_stat_obj o
    ON   o.dbid = s.dbid AND o.ts# = s.ts# AND o.obj# = s.obj# AND o.dataobj# = s.dataobj#
   AND   NVL(o.con_dbid, s.dbid) = NVL(s.con_dbid, s.dbid)
  WHERE  o.object_type IN ('INDEX','INDEX PARTITION')
)
SELECT owner, index_name, partition_name, SUM(lreads) AS logical_reads
FROM   i
GROUP  BY owner, index_name, partition_name
HAVING SUM(lreads) > 0
ORDER  BY logical_reads DESC
FETCH FIRST 50 ROWS ONLY;


--4) Top índices por leituras físicas (I/O)
PROMPT === TOP index physical reads snaps &b_id a &e_id ===

WITH s AS (
  SELECT st.dbid, st.con_dbid, st.ts#, st.obj#, st.dataobj#,
         st.physical_reads_delta AS preads
  FROM   dba_hist_seg_stat st
  JOIN   dba_hist_snapshot sn
    ON   sn.dbid = st.dbid AND sn.instance_number = st.instance_number AND sn.snap_id = st.snap_id
  WHERE  sn.snap_id BETWEEN &b_id AND &e_id
),
i AS (
  SELECT o.owner, o.object_name AS index_name, NVL(o.subobject_name,'-') AS partition_name, s.preads
  FROM   s
  JOIN   dba_hist_seg_stat_obj o
    ON   o.dbid = s.dbid AND o.ts# = s.ts# AND o.obj# = s.obj# AND o.dataobj# = s.dataobj#
   AND   NVL(o.con_dbid, s.dbid) = NVL(s.con_dbid, s.dbid)
  WHERE  o.object_type IN ('INDEX','INDEX PARTITION')
)
SELECT owner, index_name, partition_name, SUM(preads) AS physical_reads
FROM   i
GROUP  BY owner, index_name, partition_name
HAVING SUM(preads) > 0
ORDER  BY physical_reads DESC
FETCH FIRST 50 ROWS ONLY;
