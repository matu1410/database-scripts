-- Formatação
COL DISCO                   FOR A25
COL STATUS                  FOR A10
COL REDUNDANCIA             FOR A10
COL MENSAGEM                FOR A24
COL DATABASE_COMPATIBILITY  FOR A22
COL COMPATIBILITY           FOR A13
SET LINES 2000

-- Números (com 2 casas) em TB
COL "Total(TB)" FOR 999990.00
COL "Livre (TB)" FOR 999990.00
COL "Livre (%)"  FOR 990

SELECT
       group_number,
       name                         AS DISCO,
       state                        AS STATUS,
       type                         AS REDUNDANCIA,
       ROUND(total_mb/1048576, 2)   AS "Total(TB)",
       ROUND(free_mb/1048576, 2)    AS "Livre (TB)",
       ROUND(free_mb*100/total_mb,0) AS "Livre (%)",
       CASE
         WHEN ROUND(free_mb*100/total_mb,0) BETWEEN 10 AND 15 THEN '*Solicitar espaco - ASM'
         WHEN ROUND(free_mb*100/total_mb,0) <= 9 THEN '**CRITICO - ASM'
         ELSE 'OK'
       END                          AS MENSAGEM,
       database_compatibility,
       compatibility
FROM   v$asm_diskgroup
ORDER  BY 1, 2;
