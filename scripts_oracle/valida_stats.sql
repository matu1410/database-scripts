-- auto_stats_12c.sql
-- Uso: sqlplus / as sysdba @auto_stats_12c.sql

SET VERIFY OFF PAGESIZE 200 LINESIZE 220 TRIMSPOOL ON
COL client_name     FOR A40
COL status          FOR A10
COL window_name     FOR A28
COL job_name        FOR A40
COL start_time      FOR A16
COL end_time        FOR A16
COL job_duration        FOR A15
COL job_info FOR A120
COL next_start      FOR A16
COL pref            FOR A28
COL val             FOR A60
COL con_name        FOR A20

PROMPT === Contexto ===
-- Se for CDB, descomente a linha abaixo:
-- SELECT name AS con_name FROM v$containers WHERE con_id = SYS_CONTEXT('USERENV','CON_ID');
SELECT SYS_CONTEXT('USERENV','CON_NAME') AS con_name FROM dual;

PROMPT
PROMPT === Auto Optimizer Stats Collection: status ===
-- Em CDB: use CDB_AUTOTASK_CLIENT e filtre pela PDB atual (CON_ID)
SELECT client_name, status
FROM   dba_autotask_client
WHERE  client_name = 'auto optimizer stats collection';

PROMPT
PROMPT === Histórico das últimas execuções (Auto Stats) ===

SELECT job_name,
       window_name,
       job_status                                AS status,
       TO_CHAR(CAST(job_start_time AT LOCAL TIME ZONE AS DATE),'YYYY-MM-DD HH24:MI') AS start_time,
       TO_CHAR(CAST((job_start_time + job_duration) AT LOCAL TIME ZONE AS DATE),'YYYY-MM-DD HH24:MI') AS end_time,
       TO_CHAR(job_duration)                     AS duration,
       SUBSTR(job_info,1,120)                    AS additional_info
FROM   dba_autotask_job_history
WHERE  client_name = 'auto optimizer stats collection'
ORDER  BY job_start_time DESC;

PROMPT
PROMPT === Falhas recentes (se houver) ===
SELECT TO_CHAR(CAST(job_start_time AT LOCAL TIME ZONE AS DATE),'YYYY-MM-DD HH24:MI') AS start_time,
       job_status                               AS status,
       SUBSTR(job_info,1,120)                   AS additional_info
FROM   dba_autotask_job_history
WHERE  client_name = 'auto optimizer stats collection'
AND    job_status NOT IN ('SUCCEEDED','SUCCEEDED_WITH_INFO')
ORDER  BY job_start_time DESC;


PROMPT
PROMPT === Janelas de manutenção (quando o Auto Stats pode rodar) ===
-- Em CDB: DBA_SCHEDULER_WINDOWS mostra as mesmas janelas (são globais)
SELECT window_name,
       resource_plan,
       enabled,
       active,
       TO_CHAR(next_start_date,'YYYY-MM-DD HH24:MI') AS next_start
FROM   dba_scheduler_windows
WHERE  window_name LIKE '%MAINTENANCE_WINDOW%'
ORDER  BY next_start_date;

PROMPT
PROMPT === Preferências do DBMS_STATS (nível global) ===
WITH p AS (
  SELECT 'AUTOSTATS_TARGET' AS pref FROM dual UNION ALL
  SELECT 'CASCADE'          FROM dual UNION ALL
  SELECT 'ESTIMATE_PERCENT' FROM dual UNION ALL
  SELECT 'METHOD_OPT'       FROM dual UNION ALL
  SELECT 'DEGREE'           FROM dual UNION ALL
  SELECT 'STALE_PERCENT'    FROM dual UNION ALL
  SELECT 'PUBLISH'          FROM dual UNION ALL
  SELECT 'INCREMENTAL'      FROM dual
)
SELECT pref,
       DBMS_STATS.get_prefs(pref) AS val
FROM   p
ORDER  BY pref;

PROMPT
PROMPT === Amostra: últimas tabelas analisadas (TOP 20) ===
SELECT owner,
       table_name,
       TO_CHAR(last_analyzed,'YYYY-MM-DD HH24:MI:SS') AS last_analyzed,
       num_rows,
FROM   dba_tables
WHERE  last_analyzed IS NOT NULL
ORDER  BY last_analyzed DESC
FETCH FIRST 20 ROWS ONLY;

PROMPT
PROMPT === Objetos com STATS possivelmente desatualizadas (amostra TOP 20) ===
SELECT owner, table_name, stale_stats, TO_CHAR(last_analyzed,'YYYY-MM-DD HH24:MI:SS') AS last_analyzed
FROM   dba_tab_statistics
WHERE  partition_name IS NULL
AND    stale_stats = 'YES'
ORDER  BY last_analyzed NULLS FIRST
FETCH FIRST 20 ROWS ONLY;

PROMPT
PROMPT === Dicas ===
PROMPT - Para habilitar/desabilitar o Auto Stats:
PROMPT   EXEC DBMS_AUTO_TASK_ADMIN.ENABLE(client_name => ''auto optimizer stats collection'', operation => NULL, window_name => NULL);
PROMPT   EXEC DBMS_AUTO_TASK_ADMIN.DISABLE(client_name => ''auto optimizer stats collection'', operation => NULL, window_name => NULL);
PROMPT - Para ajustar preferências globais (ex.: AUTOSTATS_TARGET=AUTO):
PROMPT   EXEC DBMS_STATS.SET_GLOBAL_PREFS(''AUTOSTATS_TARGET'',''AUTO'');
PROMPT - Em ambientes CDB/PDB, rode este script em cada PDB relevante (ALTER SESSION SET CONTAINER = <PDB>).
