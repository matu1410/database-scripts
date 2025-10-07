-- Uso:
-- sqlplus / as sysdba @list_pk.sql <OWNER> <TABLE_NAME>
-- Ex.: @list_pk.sql HR EMPLOYEES

SET VERIFY OFF LINESIZE 200 PAGESIZE 100
COLUMN constraint_name FORMAT A30
COLUMN column_name     FORMAT A30
COLUMN position        FORMAT 999

SELECT uc.constraint_name,
       ucc.column_name,
       ucc.position
FROM   dba_constraints uc
JOIN   dba_cons_columns ucc
       ON uc.owner           = ucc.owner
      AND uc.constraint_name = ucc.constraint_name
WHERE  uc.constraint_type = 'P'
AND    uc.owner      = UPPER('&&p_owner')
AND    uc.table_name = UPPER('&&p_table')
ORDER BY uc.constraint_name, ucc.position;
