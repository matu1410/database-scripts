-- ==========================================================
-- Estimate HCC (QUERY HIGH) per (sub)partition + generate DDL
-- Oracle Database 12c
-- Requisitos:
--   GRANT EXECUTE ON SYS.DBMS_COMPRESSION TO <user>;
--   ALTER USER <user> QUOTA <x>G ON <scratch_tbs>;
-- Observação: HCC em disco requer Exadata / ZFS Appliance.
-- ==========================================================

-- ==== Params (ajuste aqui) ====
DEFINE p_owner        = 'NT_DR_CCR'
DEFINE p_table        = 'LOG_WORKFLOW_DETALHE'
DEFINE p_scratch_tbs  = 'PPFNTWKF_DATA'     -- tablespace de trabalho (com quota)
DEFINE p_target_tbs   = 'PPFNTWKF_DATA'     -- tablespace destino para o MOVE
-- Amostra do Compression Advisor:
--   Use DBMS_COMPRESSION.COMP_RATIO_MINROWS (rápido) ou um número (ex.: 50000)
DEFINE p_subset_rows  = 'DBMS_COMPRESSION.COMP_RATIO_MINROWS'
-- ==============================

SET SERVEROUTPUT ON SIZE UNLIMITED
SET PAGESIZE 2000 LINESIZE 320 TRIMSPOOL ON VERIFY OFF

DECLARE
  -- 12c: constante para HCC "QUERY HIGH" (equivalente ao valor 4)
  c_comp_query_high CONSTANT PLS_INTEGER := DBMS_COMPRESSION.COMP_QUERY_HIGH;

  -- Subset de linhas a amostrar (pode ser numérico, ex.: 50000)
  l_subset_rows PLS_INTEGER;

  TYPE t_row IS RECORD (
    level_lbl           VARCHAR2(12),   -- 'TABLE' / 'PARTITION' / 'SUBPARTITION'
    partition_name      VARCHAR2(128),
    subpartition_name   VARCHAR2(128),
    size_mb_curr        NUMBER,
    ratio               NUMBER,
    size_mb_after       NUMBER,
    saved_mb            NUMBER,
    saved_pct           VARCHAR2(16),
    ddl_text            VARCHAR2(1000)
  );
  TYPE t_tab IS TABLE OF t_row;
  v_rows t_tab := t_tab();

  l_blkcmp     PLS_INTEGER;
  l_blkun      PLS_INTEGER;
  l_rowcmp     PLS_INTEGER;
  l_rowun      PLS_INTEGER;
  l_ratio      NUMBER;
  l_compstr    VARCHAR2(64);
  l_bytes      NUMBER;

  l_has_part   NUMBER;
  l_has_sub    NUMBER;

  -- formata % com separador '.' e adiciona ' %' fora do model
  FUNCTION fmt_pct(r NUMBER) RETURN VARCHAR2 IS
  BEGIN
    IF r IS NULL OR r <= 0 THEN
      RETURN 'N/A';
    ELSE
      RETURN TO_CHAR(100 * (1 - (1/r)),
                     'FM9990D00',
                     'NLS_NUMERIC_CHARACTERS=.,') || ' %';
    END IF;
  END;

  -- imprime uma linha "bonita"
  PROCEDURE print_row(x t_row) IS
  BEGIN
    DBMS_OUTPUT.put_line(
      RPAD(x.level_lbl,12)||
      RPAD(NVL(x.partition_name,'-'),30)||
      RPAD(NVL(x.subpartition_name,'-'),30)||
      LPAD(NVL(TO_CHAR(x.size_mb_curr),'0'),12)||
      LPAD(CASE WHEN x.ratio IS NULL THEN 'N/A' ELSE TO_CHAR(x.ratio,'FM9990.99') END,10)||
      LPAD(NVL(TO_CHAR(x.size_mb_after),'0'),12)||
      LPAD(NVL(TO_CHAR(x.saved_mb),'0'),12)||
      LPAD(NVL(x.saved_pct,'N/A'),10)
    );
    IF x.ddl_text IS NOT NULL THEN
      DBMS_OUTPUT.put_line('  DDL: '||x.ddl_text);
    END IF;
  END;

BEGIN
  -- Resolver a expressão do subset (constante do pacote ou número)
  BEGIN
    -- Tenta avaliar como constante do pacote
    EXECUTE IMMEDIATE
      'BEGIN :x := '||'&&p_subset_rows'||'; END;'
      USING OUT l_subset_rows;
  EXCEPTION
    WHEN OTHERS THEN
      -- Tenta converter como número
      l_subset_rows := TO_NUMBER('&&p_subset_rows');
  END;

  -- Detecta se há partições e subpartições
  SELECT COUNT(*) INTO l_has_part
    FROM dba_tab_partitions
   WHERE table_owner = UPPER('&&p_owner')
     AND table_name  = UPPER('&&p_table');

  SELECT COUNT(*) INTO l_has_sub
    FROM dba_tab_subpartitions
   WHERE table_owner = UPPER('&&p_owner')
     AND table_name  = UPPER('&&p_table');

  DBMS_OUTPUT.put_line('=== Compression estimate (QUERY HIGH) ===');
  DBMS_OUTPUT.put_line('Owner/Table ....: '||UPPER('&&p_owner')||'.'||UPPER('&&p_table'));
  DBMS_OUTPUT.put_line('Scratch TS .....: '||'&&p_scratch_tbs');
  DBMS_OUTPUT.put_line('Target  TS .....: '||'&&p_target_tbs');
  DBMS_OUTPUT.put_line('Subset rows ....: '||TO_CHAR(l_subset_rows));
  DBMS_OUTPUT.put_line(
    RPAD('LEVEL',12)||RPAD('PARTITION',30)||RPAD('SUBPARTITION',30)||
    LPAD('CURR_MB',12)||LPAD('RATIO',10)||LPAD('AFTER_MB',12)||
    LPAD('SAVED_MB',12)||LPAD('SAVED_%',10)
  );

  IF l_has_part = 0 THEN
    -- =================== TABELA NÃO PARTICIONADA ===================
    -- Estimar compressão na tabela inteira
    DBMS_COMPRESSION.GET_COMPRESSION_RATIO(
      scratchtbsname  => '&&p_scratch_tbs',
      ownname         => UPPER('&&p_owner'),
      objname         => UPPER('&&p_table'),
      subobjname      => NULL,
      comptype        => c_comp_query_high,
      blkcnt_cmp      => l_blkcmp,
      blkcnt_uncmp    => l_blkun,
      row_cmp         => l_rowcmp,
      row_uncmp       => l_rowun,
      cmp_ratio       => l_ratio,
      comptype_str    => l_compstr,
      subset_numrows  => l_subset_rows,
      objtype         => DBMS_COMPRESSION.OBJTYPE_TABLE
    );

    SELECT NVL(SUM(bytes),0)
      INTO l_bytes
      FROM dba_segments
     WHERE owner        = UPPER('&&p_owner')
       AND segment_name = UPPER('&&p_table')
       AND segment_type = 'TABLE';

    v_rows.EXTEND;
    v_rows(v_rows.LAST).level_lbl         := 'TABLE';
    v_rows(v_rows.LAST).size_mb_curr      := ROUND(l_bytes/1024/1024);
    v_rows(v_rows.LAST).ratio             := l_ratio;
    v_rows(v_rows.LAST).size_mb_after     := CASE WHEN l_ratio>0 THEN ROUND((l_bytes/1024/1024)/l_ratio) END;
    v_rows(v_rows.LAST).saved_mb          := CASE WHEN l_ratio>0 THEN ROUND((l_bytes/1024/1024) - ((l_bytes/1024/1024)/l_ratio)) END;
    v_rows(v_rows.LAST).saved_pct         := fmt_pct(l_ratio);
    v_rows(v_rows.LAST).ddl_text          :=
      'ALTER TABLE '||UPPER('&&p_owner')||'.'||UPPER('&&p_table')||
      ' MOVE COMPRESS FOR QUERY HIGH TABLESPACE '||'&&p_target_tbs'||' UPDATE INDEXES;';

    print_row(v_rows(v_rows.LAST));

  ELSIF l_has_sub = 0 THEN
    -- =================== APENAS PARTIÇÕES ===================
    FOR p IN (
      SELECT partition_name, partition_position
      FROM   dba_tab_partitions
      WHERE  table_owner = UPPER('&&p_owner')
        AND  table_name  = UPPER('&&p_table')
      ORDER BY partition_position
    ) LOOP
      DBMS_COMPRESSION.GET_COMPRESSION_RATIO(
        scratchtbsname  => '&&p_scratch_tbs',
        ownname         => UPPER('&&p_owner'),
        objname         => UPPER('&&p_table'),
        subobjname      => p.partition_name,            -- PARTITION
        comptype        => c_comp_query_high,
        blkcnt_cmp      => l_blkcmp,
        blkcnt_uncmp    => l_blkun,
        row_cmp         => l_rowcmp,
        row_uncmp       => l_rowun,
        cmp_ratio       => l_ratio,
        comptype_str    => l_compstr,
        subset_numrows  => l_subset_rows,
        objtype         => DBMS_COMPRESSION.OBJTYPE_TABLE
      );

      SELECT NVL(SUM(bytes),0)
        INTO l_bytes
        FROM dba_segments
       WHERE owner          = UPPER('&&p_owner')
         AND segment_name   = UPPER('&&p_table')
         AND segment_type   = 'TABLE PARTITION'
         AND partition_name = p.partition_name;

      v_rows.EXTEND;
      v_rows(v_rows.LAST).level_lbl         := 'PARTITION';
      v_rows(v_rows.LAST).partition_name    := p.partition_name;
      v_rows(v_rows.LAST).size_mb_curr      := ROUND(l_bytes/1024/1024);
      v_rows(v_rows.LAST).ratio             := l_ratio;
      v_rows(v_rows.LAST).size_mb_after     := CASE WHEN l_ratio>0 THEN ROUND((l_bytes/1024/1024)/l_ratio) END;
      v_rows(v_rows.LAST).saved_mb          := CASE WHEN l_ratio>0 THEN ROUND((l_bytes/1024/1024) - ((l_bytes/1024/1024)/l_ratio)) END;
      v_rows(v_rows.LAST).saved_pct         := fmt_pct(l_ratio);
      v_rows(v_rows.LAST).ddl_text          :=
        'ALTER TABLE '||UPPER('&&p_owner')||'.'||UPPER('&&p_table')||
        ' MOVE PARTITION '||p.partition_name||
        ' COMPRESS FOR QUERY HIGH TABLESPACE '||'&&p_target_tbs'||' UPDATE INDEXES;';

      print_row(v_rows(v_rows.LAST));
    END LOOP;

  ELSE
    -- =================== SUBPARTIÇÕES (tabela composta) ===================
    FOR sp IN (
      SELECT p.partition_name,
             sp.subpartition_name,
             p.partition_position,
             sp.subpartition_position
      FROM   dba_tab_partitions     p
      JOIN   dba_tab_subpartitions  sp
        ON sp.table_owner = p.table_owner
       AND sp.table_name  = p.table_name
       AND sp.partition_name = p.partition_name
      WHERE  p.table_owner = UPPER('&&p_owner')
        AND  p.table_name  = UPPER('&&p_table')
      ORDER BY p.partition_position, sp.subpartition_position
    ) LOOP
      DBMS_COMPRESSION.GET_COMPRESSION_RATIO(
        scratchtbsname  => '&&p_scratch_tbs',
        ownname         => UPPER('&&p_owner'),
        objname         => UPPER('&&p_table'),
        subobjname      => sp.subpartition_name,       -- SUBPARTITION
        comptype        => c_comp_query_high,
        blkcnt_cmp      => l_blkcmp,
        blkcnt_uncmp    => l_blkun,
        row_cmp         => l_rowcmp,
        row_uncmp       => l_rowun,
        cmp_ratio       => l_ratio,
        comptype_str    => l_compstr,
        subset_numrows  => l_subset_rows,
        objtype         => DBMS_COMPRESSION.OBJTYPE_TABLE
      );

      SELECT NVL(SUM(bytes),0)
        INTO l_bytes
        FROM dba_segments
       WHERE owner          = UPPER('&&p_owner')
         AND segment_name   = UPPER('&&p_table')
         AND segment_type   = 'TABLE SUBPARTITION'
         AND partition_name = sp.subpartition_name;

      v_rows.EXTEND;
      v_rows(v_rows.LAST).level_lbl         := 'SUBPARTITION';
      v_rows(v_rows.LAST).partition_name    := sp.partition_name;
      v_rows(v_rows.LAST).subpartition_name := sp.subpartition_name;
      v_rows(v_rows.LAST).size_mb_curr      := ROUND(l_bytes/1024/1024);
      v_rows(v_rows.LAST).ratio             := l_ratio;
      v_rows(v_rows.LAST).size_mb_after     := CASE WHEN l_ratio>0 THEN ROUND((l_bytes/1024/1024)/l_ratio) END;
      v_rows(v_rows.LAST).saved_mb          := CASE WHEN l_ratio>0 THEN ROUND((l_bytes/1024/1024) - ((l_bytes/1024/1024)/l_ratio)) END;
      v_rows(v_rows.LAST).saved_pct         := fmt_pct(l_ratio);
      v_rows(v_rows.LAST).ddl_text          :=
        'ALTER TABLE '||UPPER('&&p_owner')||'.'||UPPER('&&p_table')||
        ' MOVE SUBPARTITION '||sp.subpartition_name||
        ' COMPRESS FOR QUERY HIGH TABLESPACE '||'&&p_target_tbs'||' UPDATE INDEXES;';

      print_row(v_rows(v_rows.LAST));
    END LOOP;
  END IF;

  DBMS_OUTPUT.put_line('--- Fim ---');
  DBMS_OUTPUT.put_line('Observação: para índices GLOBAIS, avalie REBUILD ao final do lote.');
END;
/
