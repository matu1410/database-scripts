-- Bind: &sql_id
COL target        FORMAT A50
COL columns_priority FORMAT A80
COL suggestion    FORMAT A200 WORD_WRAPPED

WITH plans AS (
  SELECT
    p.ROWID            AS rid,
    p.object_owner     AS owner,
    p.object_name      AS table_name,
    LOWER(NVL(p.access_predicates,'') || ' ' || NVL(p.filter_predicates,'')) AS preds
  FROM   dba_hist_sql_plan p
  WHERE  p.sql_id = '&sql_id'
    AND  p.object_owner IS NOT NULL
    AND  p.object_type = 'TABLE'
    AND (p.access_predicates IS NOT NULL OR p.filter_predicates IS NOT NULL)
),
cols AS (
  -- EQUALITY predicates: col = :bind
  SELECT owner, table_name,
         REGEXP_SUBSTR(preds,
           '([[:alnum:]_]+\.)?([[:alnum:]_]+)\s*=\s*[:[:alnum:]_]+', 1, LEVEL, NULL, 2) AS column_name,
         'EQUALITY' AS pred_type
  FROM   plans
  CONNECT BY PRIOR rid = rid
         AND PRIOR SYS_GUID() IS NOT NULL
         AND LEVEL <= 50
  UNION ALL
  -- RANGE predicates: BETWEEN, >=, <=, >, <
  SELECT owner, table_name,
         REGEXP_SUBSTR(preds,
           '([[:alnum:]_]+\.)?([[:alnum:]_]+)\s*(?:BETWEEN|>=|<=|>|<)', 1, LEVEL, NULL, 2) AS column_name,
         'RANGE' AS pred_type
  FROM   plans
  CONNECT BY PRIOR rid = rid
         AND PRIOR SYS_GUID() IS NOT NULL
         AND LEVEL <= 50
),
ranked AS (
  SELECT owner,
         table_name,
         LOWER(column_name) AS column_name,
         pred_type,
         COUNT(*) AS freq
  FROM   cols
  WHERE  column_name IS NOT NULL
  GROUP  BY owner, table_name, LOWER(column_name), pred_type
),
sel AS (
  SELECT r.owner, r.table_name, r.column_name, r.pred_type, r.freq,
         t.num_rows,
         c.num_distinct
  FROM   ranked r
  LEFT   JOIN all_tab_columns c
         ON  c.owner = r.owner
         AND c.table_name = r.table_name
         AND UPPER(c.column_name) = UPPER(r.column_name)
  LEFT   JOIN all_tables t
         ON  t.owner = r.owner
         AND t.table_name = r.table_name
),
ordered AS (
  SELECT owner, table_name, column_name, pred_type, freq, num_rows, num_distinct,
         CASE pred_type WHEN 'EQUALITY' THEN 1 ELSE 2 END AS ord
  FROM   sel
)
SELECT
  o.owner||'.'||o.table_name AS target,
  LISTAGG(o.column_name, ', ')
    WITHIN GROUP (ORDER BY ord, freq DESC,
      CASE WHEN o.num_rows > 0 AND o.num_distinct IS NOT NULL
           THEN o.num_distinct / o.num_rows END NULLS LAST) AS columns_priority,
  '/* Suggestion */ CREATE INDEX IDX_'||
  SUBSTR(o.table_name,1,20)||'_SUG_'||
  TO_CHAR(ABS(DBMS_UTILITY.GET_HASH_VALUE('&sql_id',1,99999)))||
  ' ON '||o.owner||'.'||o.table_name||'('||
  LISTAGG(o.column_name, ', ')
    WITHIN GROUP (ORDER BY ord, freq DESC,
      CASE WHEN o.num_rows > 0 AND o.num_distinct IS NOT NULL
           THEN o.num_distinct / o.num_rows END NULLS LAST)
  ||');' AS suggestion
FROM ordered o
GROUP BY o.owner, o.table_name;
