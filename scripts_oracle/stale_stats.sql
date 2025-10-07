-- === Stale stats: contagem de TABELAS (base table, sem partições) ===
-- Dica: execute com um usuário com privilégios de catálogo.

-- 1) Atualize os contadores de modificações (reflete DML recente)
EXEC DBMS_STATS.FLUSH_DATABASE_MONITORING_INFO;

-- 2) Mostre a política vigente (global)
COLUMN stale_percent FORMAT 999;
SELECT TO_NUMBER(DBMS_STATS.GET_PREFS('STALE_PERCENT')) AS stale_percent FROM dual;

-- (Opcional) Existem overrides por tabela/esquema?
-- SELECT * FROM dba_tab_stat_prefs WHERE pname='STALE_PERCENT';

-- 3) TOTAL de tabelas com STALE_STATS = 'YES'
SELECT COUNT(*) AS total_stale_tables
FROM   dba_tab_statistics
WHERE  partition_name   IS NULL
  AND  subpartition_name IS NULL
  AND  stale_stats = 'YES'
  AND  owner NOT IN (
       'SYS','SYSTEM','XDB','MDSYS','CTXSYS','ORDSYS','WMSYS','OLAPSYS',
       'DVSYS','DVF','AUDSYS','GSMADMIN_INTERNAL','APPQOSSYS','LBACSYS','OUTLN'
  );

-- 4) Contagem POR ESQUEMA
COLUMN owner FORMAT A30
SELECT owner, COUNT(*) AS stale_tables
FROM   dba_tab_statistics
WHERE  partition_name    IS NULL
  AND  subpartition_name IS NULL
  AND  stale_stats = 'YES'
  AND  owner NOT IN (
       'SYS','SYSTEM','XDB','MDSYS','CTXSYS','ORDSYS','WMSYS','OLAPSYS',
       'DVSYS','DVF','AUDSYS','GSMADMIN_INTERNAL','APPQOSSYS','LBACSYS','OUTLN'
  )
GROUP BY owner
ORDER BY stale_tables DESC;


--) Lista os objetos (tabelas)
COLUMN owner FORMAT A30

SELECT DISTINCT owner, table_name,OBJECT_TYPE,LAST_ANALYZED,STALE_STATS
FROM   dba_tab_statistics
WHERE  partition_name    IS NULL
  AND  subpartition_name IS NULL
--  AND  stale_stats = 'YES'
AND (stale_stats = 'YES' OR last_analyzed IS NULL)
  AND  owner NOT IN ('SYS','SYSTEM','XDB','MDSYS','CTXSYS','ORDSYS','WMSYS','OLAPSYS',
                     'DVSYS','DVF','AUDSYS','GSMADMIN_INTERNAL','APPQOSSYS','LBACSYS','OUTLN','SQLTXPLAIN','OGGUSER','DBSNMP','GGS_MON')
ORDER BY owner DESC, table_name;

--) List os objetos (indexes)
COLUMN owner FORMAT A30
COL INDEX_NAME format a50
SELECT DISTINCT owner, INDEX_NAME,OBJECT_TYPE,LAST_ANALYZED,STALE_STATS
FROM   dba_ind_statistics
WHERE  partition_name    IS NULL
  AND  subpartition_name IS NULL
--  AND  stale_stats = 'YES'
AND (stale_stats = 'YES' OR last_analyzed IS NULL)
  AND  owner NOT IN ('SYS','SYSTEM','XDB','MDSYS','CTXSYS','ORDSYS','WMSYS','OLAPSYS',
                     'DVSYS','DVF','AUDSYS','GSMADMIN_INTERNAL','APPQOSSYS','LBACSYS','OUTLN','SQLTXPLAIN','OGGUSER','DBSNMP','GGS_MON'
                     ,'APEX_040200')
ORDER BY owner DESC, INDEX_NAME;



-- 5) (Opcional) Detalhar as N mais “antigas” por LAST_ANALYZED
--    Remova o filtro de OWNER para ver geral, ou troque pelo seu schema.
COLUMN table_name FORMAT A40
SELECT owner, table_name, last_analyzed, num_rows, sample_size
FROM   dba_tab_statistics
WHERE  partition_name    IS NULL
  AND  subpartition_name IS NULL
  AND  stale_stats = 'YES'
  --AND  owner = UPPER('&OWNER')        -- informe um OWNER ou tecle ENTER para pular
ORDER BY last_analyzed NULLS FIRST
FETCH FIRST 100 ROWS ONLY;

-- 6) (Opcional) Se quiser contar PARTIÇÕES com STALE (não apenas a tabela-base):
-- SELECT owner, table_name, COUNT(*) stale_partitions
-- FROM   dba_tab_statistics
-- WHERE  partition_name IS NOT NULL
--   AND  stale_stats = 'YES'
-- GROUP BY owner, table_name
-- ORDER BY stale_partitions DESC;
