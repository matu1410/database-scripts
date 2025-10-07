SET SERVEROUTPUT ON
SET LINESIZE 200
COLUMN table_name FORMAT A40
COLUMN segment_size_mb FORMAT 999,999.99
COLUMN used_mb FORMAT 999,999.99
COLUMN freeable_mb FORMAT 999,999.99
COLUMN pct_gain FORMAT 999.99

DECLARE
  v_owner         VARCHAR2(30) := UPPER('&your_schema');
  v_table_name    VARCHAR2(30);
  v_segment_size  NUMBER;
  v_used_bytes    NUMBER := 0;
  v_alloc_bytes   NUMBER := 0;
  v_freeable_mb   NUMBER := 0;
  v_pct_gain      NUMBER := 0;

  -- variáveis obrigatórias para os OUTs do DBMS_SPACE
  v_unformatted_blocks NUMBER;
  v_unformatted_bytes  NUMBER;
  v_fs1_blocks         NUMBER;
  v_fs1_bytes          NUMBER;
  v_fs2_blocks         NUMBER;
  v_fs2_bytes          NUMBER;
  v_fs3_blocks         NUMBER;
  v_fs3_bytes          NUMBER;
  v_fs4_blocks         NUMBER;
  v_fs4_bytes          NUMBER;
  v_full_blocks        NUMBER;
  v_full_bytes         NUMBER;

  CURSOR c_tables IS
    SELECT segment_name AS table_name
    FROM (
      SELECT segment_name, SUM(bytes)/1024/1024 AS segment_size
      FROM dba_segments
      WHERE owner = v_owner AND segment_type = 'TABLE'
      GROUP BY segment_name
      ORDER BY segment_size DESC
    )
    WHERE ROWNUM <= 10;
BEGIN
  DBMS_OUTPUT.PUT_LINE(RPAD('TABLE_NAME', 40) || RPAD('SEGMENT_MB', 15) ||
                       RPAD('USED_MB', 15) || RPAD('FREEABLE_MB', 18) || 'PCT_GAIN');

  FOR t IN c_tables LOOP
    v_table_name := t.table_name;

    -- chama DBMS_SPACE para obter espaço real usado
    DBMS_SPACE.SPACE_USAGE (
      segment_owner      => v_owner,
      segment_name       => v_table_name,
      segment_type       => 'TABLE',
      unformatted_blocks => v_unformatted_blocks,
      unformatted_bytes  => v_unformatted_bytes,
      fs1_blocks         => v_fs1_blocks,
      fs1_bytes          => v_fs1_bytes,
      fs2_blocks         => v_fs2_blocks,
      fs2_bytes          => v_fs2_bytes,
      fs3_blocks         => v_fs3_blocks,
      fs3_bytes          => v_fs3_bytes,
      fs4_blocks         => v_fs4_blocks,
      fs4_bytes          => v_fs4_bytes,
      full_blocks        => v_full_blocks,
      full_bytes         => v_used_bytes
    );

    SELECT SUM(bytes) INTO v_alloc_bytes
    FROM dba_segments
    WHERE segment_name = v_table_name
      AND owner = v_owner
      AND segment_type = 'TABLE';

    v_segment_size := ROUND(v_alloc_bytes / 1024 / 1024, 2);
    v_freeable_mb := ROUND((v_alloc_bytes - v_used_bytes)/1024/1024, 2);

    IF v_alloc_bytes > 0 THEN
      v_pct_gain := ROUND((v_freeable_mb / v_segment_size) * 100, 2);
    ELSE
      v_pct_gain := 0;
    END IF;

    DBMS_OUTPUT.PUT_LINE(RPAD(v_table_name, 40) ||
                         RPAD(v_segment_size, 15) ||
                         RPAD(ROUND(v_used_bytes/1024/1024, 2), 15) ||
                         RPAD(v_freeable_mb, 18) ||
                         v_pct_gain);
  END LOOP;
END;
/