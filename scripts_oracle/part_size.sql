-- Uso:
-- sqlplus / as sysdba @part_sizes.sql <OWNER> <TABLE_NAME>
-- Ex.: @part_sizes.sql HR SALES

SET VERIFY OFF LINESIZE 220 PAGESIZE 100
COLUMN partition_name  FORMAT A30
COLUMN tablespace_name FORMAT A25
COLUMN data_gb         FORMAT 999,999,990.000
COLUMN lob_gb          FORMAT 999,999,990.000
COLUMN total_gb        FORMAT 999,999,990.000

WITH
p AS (
  SELECT partition_name, partition_position, tablespace_name
  FROM   dba_tab_partitions
  WHERE  table_owner = UPPER('&&p_owner')
  AND    table_name  = UPPER('&&p_table')
),
-- Tamanho dos segmentos de dados das partições da TABELA
data_bytes AS (
  SELECT s.partition_name, SUM(s.bytes) AS bytes
  FROM   dba_segments s
  WHERE  s.owner         = UPPER('&&p_owner')
  AND    s.segment_name  = UPPER('&&p_table')
  AND    s.segment_type  = 'TABLE PARTITION'
  GROUP  BY s.partition_name
),
-- Tamanho dos LOBs (LOB PARTITION + LOBINDEX PARTITION) associados a cada partição da TABELA
lob_bytes AS (
  SELECT lp.partition_name, SUM(s.bytes) AS bytes
  FROM   dba_lobs l
  JOIN   dba_lob_partitions lp
         ON lp.table_owner = l.owner
        AND lp.table_name  = l.table_name
        AND lp.column_name = l.column_name
  JOIN   dba_segments s
         ON s.owner        = l.owner
        AND s.segment_name = l.segment_name
        AND s.partition_name = lp.lob_partition_name
        AND s.segment_type IN ('LOB PARTITION','LOBINDEX PARTITION')
  WHERE  l.owner     = UPPER('&&p_owner')
  AND    l.table_name= UPPER('&&p_table')
  GROUP  BY lp.partition_name
)
SELECT p.partition_name,
       p.tablespace_name,
       ROUND(NVL(d.bytes,0) / (1024*1024*1024), 3) AS data_gb,
       ROUND(NVL(l.bytes,0) / (1024*1024*1024), 3) AS lob_gb,
       ROUND((NVL(d.bytes,0) + NVL(l.bytes,0)) / (1024*1024*1024), 3) AS total_gb
FROM   p
LEFT JOIN data_bytes d ON d.partition_name = p.partition_name
LEFT JOIN lob_bytes  l ON l.partition_name = p.partition_name
ORDER  BY p.partition_position;
