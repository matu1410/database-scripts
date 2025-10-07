-- db_diag.sql  —  Diagnóstico dinâmico (sessões, waits/locks, slow SQLs e plano por SQL_ID)
-- Uso: @db_diag.sql  (o script pergunta os parâmetros)
SET VERIFY OFF FEEDBACK ON LINESIZE 220 PAGESIZE 200 TRIMSPOOL ON TAB OFF SERVEROUTPUT ON
ALTER SESSION SET nls_date_format = 'YYYY-MM-DD HH24:MI:SS';

PROMPT ===============================================================
PROMPT ================  DIAGNÓSTICO DINÂMICO (RAC-ready)  ============
PROMPT ===============================================================

ACCEPT p_user     CHAR   DEFAULT 'ALL'    PROMPT 'Filtrar por USERNAME (ALL para todos): '
ACCEPT p_minutes  NUMBER DEFAULT 15       PROMPT 'Janela ASH em minutos (p/ waits): '
ACCEPT p_topn     NUMBER DEFAULT 20       PROMPT 'Top N (slow SQL/ASH): '
ACCEPT p_minexecs NUMBER DEFAULT 5        PROMPT 'Mínimo de execuções (slow SQL): '
ACCEPT p_sqlid    CHAR   DEFAULT 'NONE'   PROMPT 'SQL_ID para avaliar plano (NONE para pular): '

COLUMN who     NEW_VALUE g_user
SELECT UPPER('&p_user') who FROM dual;

PROMPT
PROMPT === [0] Contexto =========================================================
COL inst_name FOR A20
COL host_name FOR A30
SELECT inst_id, instance_name inst_name, host_name, sysdate AS now
FROM   gv$instance
ORDER  BY inst_id;

PROMPT
PROMPT === [1] Sessões atuais (com filtro opcional por USERNAME) ===============
COL sid_serial   FOR A13
COL username     FOR A18
COL state        FOR A10
COL wait_class   FOR A12
COL event        FOR A40
COL machine      FOR A22
COL program      FOR A28
COL sql_id       FOR A13
COL module       FOR A20
COL logon_time   FOR A19
COL blk          FOR A9

SELECT s.inst_id,
       LPAD(s.sid||','||s.serial#, 10) AS sid_serial,
       NVL(s.username,'-') AS username,
       s.status,
       s.state,
       s.wait_class,
       s.event,
       s.seconds_in_wait,
       s.blocking_instance||':'||s.blocking_session AS blk,
       s.sql_id,
       SUBSTR(s.module,1,20)  AS module,
       SUBSTR(s.machine,1,22) AS machine,
       SUBSTR(s.program,1,28) AS program,
       s.logon_time
FROM   gv$session s
WHERE  s.type = 'USER'
AND   ( '&g_user' = 'ALL' OR UPPER(s.username) LIKE UPPER('&p_user') )
and   s.status='ACTIVE'
ORDER  BY s.inst_id, s.status DESC, s.seconds_in_wait DESC;

PROMPT
PROMPT === [2] Locks / Cadeias de bloqueio (agora) =============================
COL waiter FOR A12
COL blocker FOR A9
SELECT s1.inst_id,
       s1.sid||','||s1.serial# AS waiter,
       s1.blocking_instance||':'||s1.blocking_session AS blocker,
       s1.username,
       s1.event,
       s1.seconds_in_wait
FROM   gv$session s1
WHERE  s1.blocking_session IS NOT NULL
AND   ( '&g_user' = 'ALL' OR UPPER(s1.username) LIKE UPPER('&p_user') )
ORDER  BY s1.inst_id, s1.seconds_in_wait DESC;

PROMPT
PROMPT === [3] Waits recentes por classe (ASH últimos &p_minutes min) =========
COL wait_class FOR A16
SELECT inst_id,
       wait_class,
       COUNT(*) AS samples,
       ROUND(RATIO_TO_REPORT(COUNT(*)) OVER (PARTITION BY inst_id)*100,1) AS pct
FROM   gv$active_session_history
WHERE  sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
AND   ( '&g_user' = 'ALL'
        OR user_id = (SELECT user_id FROM dba_users WHERE username = UPPER('&p_user')) )
AND    session_state = 'WAITING'
GROUP  BY inst_id, wait_class
ORDER  BY inst_id, pct DESC;

PROMPT
PROMPT === [4] SQLs mais lentos (GV$SQL — média por execução) ==================
COL parsing_schema FOR A20
COL avg_sec FOR 999,999,990.000
COL total_sec FOR 999,999,990.0
COL execs FOR 999,999,990
COL plan_hash_value FOR 9999999999
COL module FOR A22

WITH agg AS (
  SELECT /*+ MATERIALIZE */
         sql_id,
         MAX(plan_hash_value) KEEP (DENSE_RANK LAST ORDER BY elapsed_time) plan_hash_value,
         SUM(executions) execs,
         SUM(elapsed_time) ela_us,
         MIN(parsing_schema_name) parsing_schema,
         MIN(module) module
  FROM   gv$sql
  WHERE  executions > 0
  AND   ( '&g_user' = 'ALL' OR UPPER(parsing_schema_name) LIKE UPPER('&p_user') )
  GROUP  BY sql_id
)
SELECT *
FROM (
  SELECT a.sql_id,
         a.plan_hash_value,
         a.execs,
         ROUND(a.ela_us/1e6,1)                     AS total_sec,
         ROUND((a.ela_us/1e6)/NULLIF(a.execs,0),3) AS avg_sec,
         a.parsing_schema,
         a.module
  FROM   agg a
  WHERE  a.execs >= &p_minexecs
  ORDER  BY avg_sec DESC
)
WHERE ROWNUM <= &p_topn;

PROMPT
PROMPT === [5] Waits por SQL_ID no ASH (Top &p_topn em &p_minutes min) =========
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
  WHERE  ash.sample_time >= SYSTIMESTAMP - NUMTODSINTERVAL(&p_minutes,'MINUTE')
  AND   ( '&g_user' = 'ALL'
          OR ash.user_id = (SELECT user_id FROM dba_users WHERE username = UPPER('&p_user')) )
  GROUP  BY ash.sql_id
  ORDER  BY samples DESC
)
WHERE ROWNUM <= &p_topn;

PROMPT
PROMPT === [6] (Opcional) Inspeção de plano para um SQL_ID =====================
COL child FOR 9999
COL phv FOR 9999999999
COL execs FOR 999,999,990
COL last_active FOR A19
SELECT '&p_sqlid' AS sql_id_dummy FROM dual;

-- Lista children disponíveis, se um SQL_ID foi informado:
SELECT inst_id, child_number AS child, plan_hash_value AS phv, executions AS execs,
       TO_CHAR(last_active_time,'YYYY-MM-DD HH24:MI:SS') AS last_active
FROM   gv$sql
WHERE  '&p_sqlid' <> 'NONE'
AND    sql_id = '&p_sqlid'
ORDER  BY inst_id, child;

-- Mostra o(s) plano(s) em uso (se existir no cache):
SELECT *
FROM   TABLE(dbms_xplan.display_cursor(
         CASE WHEN '&p_sqlid'='NONE' THEN NULL ELSE '&p_sqlid' END,
         NULL,
         'ALLSTATS LAST +OUTLINE +NOTE'));

PROMPT
PROMPT === Fim. Dicas ==========================================================
PROMPT - Ajuste &p_minexecs para evitar outliers.
PROMPT - Se "SQL_ID ... cannot be found", reexecute o SQL ou use DISPLAY_AWR.
PROMPT - Para bloquear plano ruim, use SPM (baseline FIXED) e purge no RAC.
