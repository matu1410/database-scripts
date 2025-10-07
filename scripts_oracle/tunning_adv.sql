-- Uso:
-- sqlplus / as sysdba @sql_tune.sql <SQL_ID>

SET VERIFY OFF
SET SERVEROUTPUT ON
SET LONG 65536
SET LONGCHUNKSIZE 65536
SET LINESIZE 200

-- Recebe o SQL_ID como parâmetro
DEFINE v_sqlid='&1'

DECLARE
    l_sql_tune_task_id VARCHAR2(100);
    l_task_name        VARCHAR2(200);
BEGIN
    -- Nome único para o task (pode incluir timestamp se quiser)
    l_task_name := '&v_sqlid' || '_tuning_task';

    -- Criação da task
    l_sql_tune_task_id := DBMS_SQLTUNE.create_tuning_task (
        sql_id      => '&v_sqlid',
        scope       => DBMS_SQLTUNE.scope_comprehensive,
        time_limit  => 500,
        task_name   => l_task_name,
        description => 'Tuning task for SQL_ID=&v_sqlid'
    );

    DBMS_OUTPUT.put_line('Task created: ' || l_sql_tune_task_id);

    -- Execução da task
    DBMS_SQLTUNE.execute_tuning_task(task_name => l_task_name);
    DBMS_OUTPUT.put_line('Task executed: ' || l_task_name);
END;
/

-- Exibir o relatório
COLUMN report FORMAT A200
SELECT DBMS_SQLTUNE.report_tuning_task('&v_sqlid'||'_tuning_task') AS report
FROM dual;

