-- rac_waits.sql
-- Uso: @rac_waits.sql <MINUTOS_LOOKBACK>
DEF p_minutes = '&1';
SET VERIFY OFF FEEDBACK ON LINESIZE 220 PAGESIZE 200 TRIMSPOOL ON TAB OFF
ALTER SESSION SET nls_date_format = 'YYYY-MM-DD HH24:MI:SS';

PROMPT =========================================================================
PROMPT ===============  RAC Waits Overview  (Last &p_minutes minutes) ==========
PROMPT =========================================================================

COL inst_id           FOR 99
COL event             FOR A45
COL wait_class        FOR A14
COL samples           FOR 999,999,990
COL avg_ms            FOR 999,999,990.0
COL pct               FOR 990.0
COL user_io_pct       FOR 990.0
COL cluster_pct       FOR 990.0
COL concurrency_pct   FOR 990.0
COL scheduler_pct     FOR 990.0

PROMPT --- [1] Top waits by instance (GV$ACTIVE_SESSION_HISTORY) ---------------

WITH ash AS (
  SELECT inst_id,
         event,
         wait_class,
         COUNT(*) AS samples,
         AVG(time_waited)/1000 AS avg_ms
  FROM   gv$active_session_history
  WHERE  sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
  AND    session_state = 'WAITING'
  GROUP BY inst_id, event, wait_class
),
tot AS (
  SELECT inst_id, SUM(samples) AS tot_samples
  FROM   ash
  GROUP BY inst_id
)
SELECT a.inst_id,
       a.event,
       a.wait_class,
       a.samples,
       a.avg_ms,
       ROUND((a.samples / t.tot_samples) * 100,1) AS pct
FROM   ash a
JOIN   tot t USING (inst_id)
ORDER  BY a.inst_id, pct DESC, a.samples DESC;


PROMPT
PROMPT --- [2] Wait mix by class (share of time waiting, ASH) ------------------
COL wait_class FOR A16
SELECT inst_id,
       wait_class,
       COUNT(*) AS samples,
       ROUND( RATIO_TO_REPORT(COUNT(*)) OVER (PARTITION BY inst_id) * 100, 1) AS pct
FROM   gv$active_session_history
WHERE  sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
AND    session_state = 'WAITING'
GROUP  BY inst_id, wait_class
ORDER  BY inst_id, pct DESC;

PROMPT
PROMPT --- [3] Current active/blocked sessions now (GV$SESSION) ----------------
COL username           FOR A18
COL machine            FOR A22
COL program            FOR A28
COL sql_id             FOR A13
COL event              FOR A40
COL state              FOR A10
COL sid_serial         FOR A17
COL blk                FOR A7

SELECT s.inst_id,
       LPAD(s.sid||','||s.serial#, 10) sid_serial,
       NVL(s.username,'-') username,
       s.sql_id,
       s.event,
       s.state,
       s.wait_class,
       s.seconds_in_wait,
       s.blocking_instance||':'||s.blocking_session AS blk,
       SUBSTR(s.machine,1,22)  AS machine,
       SUBSTR(s.program,1,28)  AS program
FROM   gv$session s
WHERE  s.type = 'USER'
AND    s.status = 'ACTIVE'
ORDER  BY s.inst_id, s.blocking_instance NULLS LAST, s.seconds_in_wait DESC;

PROMPT
PROMPT --- [4] Global Cache (gc%) hotspots (ASH) -------------------------------
-- Enfatiza latência em interconexão / disputas de buffer entre instâncias.
COL object_name FOR A40
WITH ash AS (
  SELECT a.inst_id, a.event, a.current_obj# obj#, COUNT(*) samples
  FROM   gv$active_session_history a
  WHERE  a.sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
  AND    a.session_state = 'WAITING'
  AND    a.event LIKE 'gc %'
  GROUP  BY a.inst_id, a.event, a.current_obj#
)
SELECT a.inst_id,
       a.event,
       o.owner||'.'||o.object_name AS object_name,
       a.samples
FROM   ash a
LEFT   JOIN dba_objects o ON o.object_id = a.obj#
ORDER  BY a.inst_id, a.samples DESC, a.event
FETCH  FIRST 60 ROWS WITH TIES;

PROMPT
PROMPT --- [5] Enqueue/contention (ASH: enq:% / buffer busy / cursor: pin) -----
COL detail FOR A48
WITH ash AS (
  SELECT inst_id,
         CASE
           WHEN event LIKE 'enq:%' THEN 'ENQUEUE'
           WHEN event LIKE 'buffer busy%' THEN 'BUFFER BUSY'
           WHEN event LIKE 'cursor: pin%' THEN 'CURSOR PIN'
           ELSE 'OTHER'
         END AS cat,
         event,
         COUNT(*) samples
  FROM   gv$active_session_history
  WHERE  sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
  AND    session_state = 'WAITING'
  AND   (event LIKE 'enq:%' OR event LIKE 'buffer busy%' OR event LIKE 'cursor: pin%')
  GROUP  BY inst_id, event
)
SELECT inst_id,
       cat,
       event AS detail,
       samples
FROM   ash
ORDER  BY inst_id, samples DESC;

PROMPT
PROMPT --- [6] System-level wait deltas by instance (GV$SYSTEM_EVENT) ----------
-- Snapshot aproximado: diferença desde startup. Útil para ver “agora” vs “antes”.
COL total_waits  FOR 999,999,999,990
COL time_waited  FOR 999,999,999,990
COL avg_ms       FOR 999,999,990.0
SELECT inst_id,
       event,
       total_waits,
       time_waited,
       CASE WHEN total_waits>0 THEN (time_waited*10)/total_waits END AS avg_ms
FROM   gv$system_event
WHERE  wait_class <> 'Idle'
ORDER  BY inst_id, time_waited DESC
FETCH  FIRST 120 ROWS WITH TIES;

PROMPT
PROMPT --- [7] Active SQL by time waited in ASH (top SQL_ID per instância) -----
COL sql_id  FOR A13
COL pct     FOR 990.0
SELECT inst_id,
       sql_id,
       COUNT(*) samples,
       ROUND(RATIO_TO_REPORT(COUNT(*)) OVER (PARTITION BY inst_id)*100,1) pct
FROM   gv$active_session_history
WHERE  sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
GROUP  BY inst_id, sql_id
ORDER  BY inst_id, samples DESC
FETCH  FIRST 50 ROWS WITH TIES;

PROMPT
PROMPT --- [8] Blocking chains agora (GV$SESSION) ------------------------------
COL blocker FOR A9
COL waiter  FOR A9
SELECT s1.inst_id,
       s1.sid||','||s1.serial# AS waiter,
       s1.blocking_instance||':'||s1.blocking_session AS blocker,
       s1.event,
       s1.seconds_in_wait
FROM   gv$session s1
WHERE  s1.blocking_session IS NOT NULL
ORDER  BY s1.inst_id, s1.seconds_in_wait DESC;

PROMPT =========================================================================
PROMPT Dica: se GC dominar, verifique interconexão (MTU, latência), colocation
PROMPT       de blocos “quentes”, partição/affinity, e parâmetros de PARALLEL/UNDO.
PROMPT =========================================================================

UNDEF p_minutes
