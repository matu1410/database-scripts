-- Usage:
-- sqlplus / as sysdba @table_info.sql <OWNER> <TABLE_NAME>
-- Ex.: @table_info.sql HR EMPLOYEES

SET VERIFY OFF FEEDBACK ON LINESIZE 220 PAGESIZE 100
COLUMN owner           FORMAT A20
COLUMN table_name      FORMAT A35
COLUMN partitioned     FORMAT A4
COLUMN tablespace_name FORMAT A25
COLUMN last_analyzed   FORMAT A20
COLUMN stale_stats     FORMAT A5
COLUMN num_rows        FORMAT 999,999,999,999
COLUMN idx_count       FORMAT 9999
COLUMN part_count      FORMAT 999,999
COLUMN table_mb        FORMAT 999,999,990.00
COLUMN lob_mb          FORMAT 999,999,990.00
COLUMN overflow_mb     FORMAT 999,999,990.00
COLUMN total_table_mb  FORMAT 999,999,990.00
COLUMN index_mb        FORMAT 999,999,990.00

-- New columns for PK / Index report sections
COLUMN pk_name         FORMAT A35
COLUMN pk_status       FORMAT A10
COLUMN pk_index_name   FORMAT A35
COLUMN pk_columns      FORMAT A200
COLUMN index_name      FORMAT A40
COLUMN index_type      FORMAT A18
COLUMN uniqueness      FORMAT A10
COLUMN visibility      FORMAT A10
COLUMN idx_status      FORMAT A10
COLUMN idx_partitioned FORMAT A3
COLUMN idx_ts          FORMAT A25
COLUMN idx_comp        FORMAT A8
COLUMN idx_cols        FORMAT A200
COLUMN idx_mb          FORMAT 999,999,990.00

DEFINE p_owner='&1'
DEFINE p_table='&2'

WITH
-- ========= Table / LOB / Overflow size (includes partitions/subpartitions) =========
tab_seg AS (
  SELECT s.owner, s.segment_name, SUM(s.bytes) AS bytes
  FROM   dba_segments s
  WHERE  s.owner = UPPER('&&p_owner')
  AND    s.segment_name = UPPER('&&p_table')
  AND    s.segment_type IN ('TABLE','TABLE PARTITION','TABLE SUBPARTITION',
                            'INDEX ORGANIZED TABLE','INDEX ORGANIZED TABLE PARTITION','INDEX ORGANIZED TABLE SUBPARTITION')
  GROUP BY s.owner, s.segment_name
),
lob_seg AS (
  SELECT l.owner, l.table_name, SUM(s.bytes) AS bytes
  FROM   dba_lobs l
         JOIN dba_segments s
           ON s.owner = l.owner
          AND s.segment_name = l.segment_name
  WHERE  l.owner = UPPER('&&p_owner')
  AND    l.table_name = UPPER('&&p_table')
  AND    s.segment_type IN ('LOBSEGMENT','LOB PARTITION','LOB SUBPARTITION')
  GROUP BY l.owner, l.table_name
),
ovf_seg AS (
  SELECT s.owner, s.segment_name, SUM(s.bytes) AS bytes
  FROM   dba_segments s
  WHERE  s.owner = UPPER('&&p_owner')
  AND    s.segment_name = UPPER('&&p_table')
  AND    ( s.segment_type LIKE '%OVERFLOW%' )
  GROUP BY s.owner, s.segment_name
),
-- ========= Index count and total size for the table =========
idx_seg AS (
  SELECT i.table_owner AS owner,
         i.table_name,
         COUNT(DISTINCT i.index_name) AS idx_count,
         SUM(s.bytes) AS bytes
  FROM   dba_indexes i
         LEFT JOIN dba_segments s
           ON s.owner = i.owner
          AND s.segment_name = i.index_name
          AND s.segment_type IN ('INDEX','INDEX PARTITION','INDEX SUBPARTITION')
  WHERE  i.table_owner = UPPER('&&p_owner')
  AND    i.table_name  = UPPER('&&p_table')
  GROUP BY i.table_owner, i.table_name
),
-- ========= Partition count =========
part_info AS (
  SELECT p.table_owner AS owner,
         p.table_name,
         COUNT(*) AS part_count
  FROM   dba_tab_partitions p
  WHERE  p.table_owner = UPPER('&&p_owner')
  AND    p.table_name  = UPPER('&&p_table')
  GROUP BY p.table_owner, p.table_name
)
-- ========= Main table summary row =========
SELECT
  t.owner,
  t.table_name,
  t.tablespace_name,
  t.partitioned,
  NVL(ROUND(ts.bytes/1024/1024,2),0)           AS table_mb,
  NVL(ROUND(ls.bytes/1024/1024,2),0)           AS lob_mb,
  NVL(ROUND(os.bytes/1024/1024,2),0)           AS overflow_mb,
  NVL(ROUND((NVL(ts.bytes,0)+NVL(ls.bytes,0)+NVL(os.bytes,0))/1024/1024,2),0) AS total_table_mb,
  NVL(ROUND(ix.bytes/1024/1024,2),0)           AS index_mb,
  NVL(ix.idx_count,0)                          AS idx_count,
  NVL(pi.part_count,0)                         AS part_count,
  s.num_rows,
  s.stale_stats,
  TO_CHAR(s.last_analyzed,'YYYY-MM-DD HH24:MI:SS') AS last_analyzed
FROM dba_tables t
LEFT JOIN tab_seg ts
       ON ts.owner = t.owner
      AND ts.segment_name = t.table_name
LEFT JOIN lob_seg ls
       ON ls.owner = t.owner
      AND ls.table_name = t.table_name
LEFT JOIN ovf_seg os
       ON os.owner = t.owner
      AND os.segment_name = t.table_name
LEFT JOIN idx_seg ix
       ON ix.owner = t.owner
      AND ix.table_name = t.table_name
LEFT JOIN part_info pi
       ON pi.owner = t.owner
      AND pi.table_name = t.table_name
LEFT JOIN dba_tab_statistics s
       ON s.owner = t.owner
      AND s.table_name = t.table_name
      AND s.partition_name IS NULL    -- Global (table-level) stats
WHERE t.owner = UPPER('&&p_owner')
  AND t.table_name = UPPER('&&p_table')
;

PROMPT
PROMPT ============= PRIMARY KEY (name, status, backing index, columns) =============
WITH pkc AS (
  SELECT c.owner,
         c.table_name,
         c.constraint_name,
         c.status,
         c.deferrable,
         c.deferred,
         c.index_owner,
         c.index_name
  FROM   dba_constraints c
  WHERE  c.constraint_type = 'P'
  AND    c.owner      = UPPER('&&p_owner')
  AND    c.table_name = UPPER('&&p_table')
),
pkcols AS (
  SELECT cc.owner,
         cc.table_name,
         cc.constraint_name,
         LISTAGG(cc.column_name, ', ') WITHIN GROUP (ORDER BY cc.position) AS pk_columns
  FROM   dba_cons_columns cc
  WHERE  cc.owner          = UPPER('&&p_owner')
  AND    cc.table_name     = UPPER('&&p_table')
  AND    cc.constraint_name IN (SELECT constraint_name FROM pkc)
  GROUP BY cc.owner, cc.table_name, cc.constraint_name
)
SELECT p.owner,
       p.table_name,
       p.constraint_name     AS pk_name,
       p.status              AS pk_status,
       p.index_owner,
       p.index_name          AS pk_index_name,
       i.uniqueness,
       pk.pk_columns
FROM   pkc p
LEFT JOIN dba_indexes i
       ON i.owner = p.index_owner
      AND i.index_name = p.index_name
LEFT JOIN pkcols pk
       ON pk.owner = p.owner
      AND pk.table_name = p.table_name
      AND pk.constraint_name = p.constraint_name
;

PROMPT
PROMPT ============= INDEXES (one row per index, with ordered columns/expressions) =============
-- Nota: Para índices function-based, a expressão (LONG) é convertida p/ CLOB via DBMS_XMLGEN.
-- Requer EXECUTE em DBMS_XMLGEN. Caso não possua, peça grant: GRANT EXECUTE ON DBMS_XMLGEN TO <USER>;

WITH idx_base AS (
  SELECT i.owner,
         i.index_name,
         i.table_owner,
         i.table_name,
         i.index_type,
         i.uniqueness,
         i.status,
         i.visibility,
         i.partitioned,
         i.compression,
         i.tablespace_name,
         SUM(s.bytes) AS bytes
  FROM   dba_indexes i
  LEFT JOIN dba_segments s
    ON s.owner = i.owner
   AND s.segment_name = i.index_name
   AND s.segment_type IN ('INDEX','INDEX PARTITION','INDEX SUBPARTITION')
  WHERE  i.table_owner = UPPER('&&p_owner')
  AND    i.table_name  = UPPER('&&p_table')
  GROUP BY i.owner, i.index_name, i.table_owner, i.table_name, i.index_type, i.uniqueness,
           i.status, i.visibility, i.partitioned, i.compression, i.tablespace_name
),
-- Colunas do índice (para posição, nome e descendente)
ic AS (
  SELECT index_owner AS owner,
         index_name,
         table_owner,
         table_name,
         column_position,
         column_name,
         NVL(descend,'ASC') AS descend
  FROM   dba_ind_columns
  WHERE  table_owner = UPPER('&&p_owner')
  AND    table_name  = UPPER('&&p_table')
),
-- Função escalar em SQL para pegar a expressão (LONG) como CLOB por posição
-- (evita ORA-00932). Se não existir expressão para a posição, retorna NULL.
expr_by_pos AS (
  SELECT b.owner,
         b.index_name,
         b.table_owner,
         b.table_name,
         c.column_position,
         -- Converte o LONG em CLOB via DBMS_XMLGEN + XMLTYPE
         EXTRACT(
           XMLTYPE(
             DBMS_XMLGEN.GETXML(
               'SELECT column_expression FROM dba_ind_expressions '||
               'WHERE index_owner = '''||b.owner||''' '||
               'AND index_name = '''||b.index_name||''' '||
               'AND table_owner = '''||b.table_owner||''' '||
               'AND table_name = '''||b.table_name||''' '||
               'AND column_position = '||c.column_position
             )
           ),
           '/ROWSET/ROW/COLUMN_EXPRESSION/text()'
         ).getClobVal() AS expr_clob
  FROM   idx_base b
  JOIN   ic c
    ON   c.owner = b.owner
   AND   c.index_name = b.index_name
   AND   c.table_owner = b.table_owner
   AND   c.table_name  = b.table_name
),
-- Monta, por posição, a melhor representação: expressão (se existir) senão nome da coluna
cols AS (
  SELECT c.owner,
         c.index_name,
         c.column_position,
         COALESCE( e.expr_clob, c.column_name ) AS col_or_expr,
         c.descend
  FROM   ic c
  LEFT JOIN expr_by_pos e
    ON e.owner = c.owner
   AND e.index_name = c.index_name
   AND e.table_owner = c.table_owner
   AND e.table_name  = c.table_name
   AND e.column_position = c.column_position
),
-- Agrega as colunas/expressões ordenadas por posição
cols_agg AS (
  SELECT owner,
         index_name,
         LISTAGG(
           col_or_expr ||
           CASE WHEN descend = 'DESC' THEN ' DESC' ELSE '' END,
           ', '
         ) WITHIN GROUP (ORDER BY column_position) AS idx_cols
  FROM   cols
  GROUP BY owner, index_name
)
SELECT
  b.owner,
  b.index_name,
  b.index_type,
  b.uniqueness,
  b.visibility,
  b.status          AS idx_status,
  CASE WHEN b.partitioned = 'YES' THEN 'YES' ELSE 'NO' END AS idx_partitioned,
  b.tablespace_name AS idx_ts,
  b.compression     AS idx_comp,
  NVL(ROUND(b.bytes/1024/1024,2),0) AS idx_mb,
  a.idx_cols
FROM   idx_base b
LEFT JOIN cols_agg a
  ON a.owner = b.owner
 AND a.index_name = b.index_name
ORDER BY b.owner, b.index_name;
