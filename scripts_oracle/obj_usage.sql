-- Uso:
-- sqlplus / as sysdba @check_object_usage.sql <OWNER> <OBJECT_NAME>
-- Exemplo: @check_object_usage.sql HR EMPLOYEES

SET LINESIZE 200 PAGESIZE 100
COLUMN source FORMAT A30
COLUMN info   FORMAT A150

DEFINE p_owner='&1'
DEFINE p_object='&2'

PROMPT
PROMPT ====== Verificação de uso do objeto &p_owner..&p_object ======

-- 1) Consultas em cache de SQL (últimos SQLs que estão em memória)
SELECT 'V$SQL' AS source,
       sql_id || ' (' || executions || ' execs)' AS info
FROM   v$sql
WHERE  parsing_schema_name = UPPER('&&p_owner')
AND    sql_text LIKE '%'||UPPER('&&p_object')||'%'
AND    ROWNUM <= 20;

-- 2) Planos em cache usando o objeto
SELECT 'V$SQL_PLAN' AS source,
       sql_id || ' step='||operation||' '||object_owner||'.'||object_name AS info
FROM   v$sql_plan
WHERE  object_owner = UPPER('&&p_owner')
AND    object_name  = UPPER('&&p_object')
AND    ROWNUM <= 20;

-- 3) Estatísticas de segmento (acessos a nível de objeto)
SELECT 'V$SEGMENT_STATISTICS' AS source,
       statistic_name || ' = '|| value AS info
FROM   v$segment_statistics
WHERE  owner        = UPPER('&&p_owner')
AND    object_name  = UPPER('&&p_object')
AND    value       > 0
ORDER BY statistic_name;

-- 4) Uso de índice (se o objeto for índice, checar V$OBJECT_USAGE)
SELECT 'V$OBJECT_USAGE' AS source,
       index_name || ' monitored='||monitoring||' used='||used||' start='||to_char(start_monitoring,'YYYY-MM-DD HH24:MI') AS info
FROM   v$object_usage
WHERE  index_name = UPPER('&&p_object')
AND    table_owner = UPPER('&&p_owner');

-- 5) Histórico AWR (se Diagnostic Pack licenciado)
-- mostra planos que referenciaram o objeto no passado
SELECT 'DBA_HIST_SQL_PLAN' AS source,
       sql_id || ' ('||object_owner||'.'||object_name||')' AS info
FROM   dba_hist_sql_plan
WHERE  object_owner = UPPER('&&p_owner')
AND    object_name  = UPPER('&&p_object')
AND    ROWNUM <= 20;
