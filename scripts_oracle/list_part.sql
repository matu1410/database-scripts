-- ========= Parâmetros =========
DEFINE p_owner = 'NT_DR_CBR'
DEFINE p_table = 'LOG_WORKFLOW_DETALHE'

-- ========= Formatação =========
SET PAGES 20000
SET LINES 20000
COL OWNER           FOR A20
COL TABLE_NAME      FOR A32
COL PARTITION_NAME  FOR A32
COL COMPRESSION     FOR A10
COL COMPRESS_FOR    FOR A22
COL HIGH_VALUE_EXPR FOR A70
COL CUTOFF_DT       FOR A19

PROMPT === PARTIÇÕES (TABLE PARTITIONS) ===
WITH hv AS (
  SELECT p.table_owner, p.table_name, p.partition_name,
         EXTRACTVALUE(
           XMLTYPE(DBMS_XMLGEN.GETXML(
             'select high_value from dba_tab_partitions '||
             'where table_owner='''||p.table_owner||''' '||
             'and table_name='''||p.table_name||''' '||
             'and partition_name='''||p.partition_name||''''
           )),
           '/ROWSET/ROW/HIGH_VALUE'
         ) AS high_value_text
  FROM   dba_tab_partitions p
  WHERE  p.table_owner = UPPER('&p_owner')
  AND    p.table_name  = UPPER('&p_table')
)
SELECT p.table_owner   AS owner,
       p.table_name,
       p.partition_position AS pos,
       p.partition_name,
       p.tablespace_name,
       p.compression,
       p.compress_for,
       hv.high_value_text   AS high_value_expr,
       CASE
         WHEN REGEXP_LIKE(hv.high_value_text, '^\s*TO_DATE', 'i') THEN
           TO_CHAR(
             TO_DATE(
               TRIM(REGEXP_SUBSTR(hv.high_value_text, '''([^'']+)''', 1, 1, NULL, 1)),
               'SYYYY-MM-DD HH24:MI:SS'
             ),
             'YYYY-MM-DD HH24:MI:SS'
           )
         WHEN REGEXP_LIKE(hv.high_value_text, '^\s*TIMESTAMP', 'i') THEN
           TO_CHAR(
             CAST(
               TO_TIMESTAMP(
                 TRIM(REGEXP_SUBSTR(hv.high_value_text, '''([^'']+)''', 1, 1, NULL, 1)),
                 'YYYY-MM-DD HH24:MI:SS.FF'
               ) AS DATE
             ),
             'YYYY-MM-DD HH24:MI:SS'
           )
         ELSE NULL
       END AS cutoff_dt
FROM   dba_tab_partitions p
JOIN   hv
  ON   hv.table_owner    = p.table_owner
 AND   hv.table_name     = p.table_name
 AND   hv.partition_name = p.partition_name
ORDER  BY p.partition_position;

PROMPT
PROMPT === SUBPARTIÇÕES (TABLE SUBPARTITIONS), se houver ===
COL SUBPARTITION_NAME FOR A32

WITH hv AS (
  SELECT sp.table_owner, sp.table_name, sp.partition_name, sp.subpartition_name,
         EXTRACTVALUE(
           XMLTYPE(DBMS_XMLGEN.GETXML(
             'select high_value from dba_tab_subpartitions '||
             'where table_owner='''||sp.table_owner||''' '||
             'and table_name='''||sp.table_name||''' '||
             'and partition_name='''||sp.partition_name||''' '||
             'and subpartition_name='''||sp.subpartition_name||''''
           )),
           '/ROWSET/ROW/HIGH_VALUE'
         ) AS high_value_text
  FROM   dba_tab_subpartitions sp
  WHERE  sp.table_owner = UPPER('&p_owner')
  AND    sp.table_name  = UPPER('&p_table')
)
SELECT sp.table_owner   AS owner,
       sp.table_name,
       sp.partition_name,
       sp.subpartition_position AS subpos,
       sp.subpartition_name,
       sp.tablespace_name,
       sp.compression,
       sp.compress_for,
       hv.high_value_text       AS high_value_expr,
       CASE
         WHEN REGEXP_LIKE(hv.high_value_text, '^\s*TO_DATE', 'i') THEN
           TO_CHAR(
             TO_DATE(
               TRIM(REGEXP_SUBSTR(hv.high_value_text, '''([^'']+)''', 1, 1, NULL, 1)),
               'SYYYY-MM-DD HH24:MI:SS'
             ),
             'YYYY-MM-DD HH24:MI:SS'
           )
         WHEN REGEXP_LIKE(hv.high_value_text, '^\s*TIMESTAMP', 'i') THEN
           TO_CHAR(
             CAST(
               TO_TIMESTAMP(
                 TRIM(REGEXP_SUBSTR(hv.high_value_text, '''([^'']+)''', 1, 1, NULL, 1)),
                 'YYYY-MM-DD HH24:MI:SS.FF'
               ) AS DATE
             ),
             'YYYY-MM-DD HH24:MI:SS'
           )
         ELSE NULL
       END AS cutoff_dt
FROM   dba_tab_subpartitions sp
JOIN   hv
  ON   hv.table_owner       = sp.table_owner
 AND   hv.table_name        = sp.table_name
 AND   hv.partition_name    = sp.partition_name
 AND   hv.subpartition_name = sp.subpartition_name
ORDER  BY sp.partition_name, sp.subpartition_position;
