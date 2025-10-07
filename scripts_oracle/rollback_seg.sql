-- Transações abertas (local) por sessão
SELECT
    s.inst_id,
    s.sid, s.serial#,
    s.username,
    s.osuser,
    s.machine,
    s.program,
    s.status AS sess_status,
    t.xidusn||'.'||t.xidslot||'.'||t.xidsqn AS xid,
    TO_CHAR(t.start_time, 'YYYY-MM-DD HH24:MI:SS') AS tx_start_time,
    t.used_urec                              AS undo_records,
    ROUND(t.used_ublk*8/1024, 2)             AS undo_mb,         -- 8KB/block
    s.sql_id,
    s.event,
    s.state,
    s.seconds_in_wait,
    s.blocking_session,
    s.blocking_instance
FROM   gv$transaction t
JOIN   gv$session s
  ON   s.inst_id = t.inst_id
 AND   s.saddr   = t.ses_addr
ORDER  BY t.start_time;


SELECT *
FROM (
  SELECT s.inst_id, s.sid, s.serial#, s.username,
         t.xidusn||'.'||t.xidslot||'.'||t.xidsqn AS xid,
         TO_CHAR(t.start_time,'YYYY-MM-DD HH24:MI:SS') AS tx_start_time,
         ROUND(t.used_ublk*8/1024,2) AS undo_mb,
         s.event, s.sql_id,
         (SYS_EXTRACT_UTC(SYSTIMESTAMP) - CAST(t.start_time AS TIMESTAMP)) AS tx_age
  FROM   gv$transaction t
  JOIN   gv$session s ON s.inst_id=t.inst_id AND s.saddr=t.ses_addr
  ORDER  BY t.start_time
)
ORDER BY tx_age DESC;
