-- Uso:
-- sqlplus / as sysdba @part_sizes_total.sql <OWNER> <TABLE_NAME>
-- Ex.: @part_sizes_total.sql HR SALES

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
data_bytes AS (
  SELECT s.partition_name, SUM(s.bytes) AS bytes
  FROM   dba_segments s
  WHERE  s.owner         = UPPER('&&p_owner')
  AND    s.segment_name  = UPPER('&&p_table')
  AND    s.segment_type  = 'TABLE PARTITION'
  GROUP  BY s.partition_name
),
lob_bytes AS (
  SELECT lp.partition_name, SUM(s.bytes) AS bytes
  FROM   dba_lobs l
  JOIN   dba_lob_partitions lp
         ON lp.table_owner = l.owner
        AND lp.table_name  = l.table_name
        AND lp.column_name = l.column_name
  JOIN   dba_segments s
         ON s.owner           = l.owner
        AND s.segment_name    = l.segment_name
        AND s.partition_name  = lp.lob_partition_name
        AND s.segment_type   IN ('LOB PARTITION','LOBINDEX PARTITION')
  WHERE  l.owner      = UPPER('&&p_owner')
  AND    l.table_name = UPPER('&&p_table')
  GROUP  BY lp.partition_name
)
SELECT
  CASE WHEN GROUPING(p.partition_name) = 1 THEN 'TOTAL'
       ELSE p.partition_name END                       AS partition_name,
  CASE WHEN GROUPING(p.partition_name) = 1 THEN NULL
       ELSE p.tablespace_name END                      AS tablespace_name,
  ROUND(SUM(NVL(d.bytes,0)) / (1024*1024*1024), 3)    AS data_gb,
  ROUND(SUM(NVL(l.bytes,0)) / (1024*1024*1024), 3)    AS lob_gb,
  ROUND(SUM(NVL(d.bytes,0) + NVL(l.bytes,0)) 
        / (1024*1024*1024), 3)                        AS total_gb
FROM   p
LEFT JOIN data_bytes d ON d.partition_name = p.partition_name
LEFT JOIN lob_bytes  l ON l.partition_name = p.partition_name
GROUP BY GROUPING SETS (
  (p.partition_name, p.tablespace_name, p.partition_position), -- linhas por partição
  ()                                                          -- linha TOTAL
)
ORDER BY
  CASE WHEN GROUPING(p.partition_name) = 1 THEN 1 ELSE 0 END, -- TOTAL por último
  MIN(p.partition_position);
