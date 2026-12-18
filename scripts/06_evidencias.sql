-- =============================================================
-- 06_evidencias.sql
-- Conexão: usuário lab_tuning, serviço XEPDB1 (conexão LAB_TUNING_DOCKER)
-- Execução: uma consulta por vez, com Ctrl+Enter. Exige o benchmark já
--           executado e o GRANT SELECT_CATALOG_ROLE TO lab_tuning, dado pelo
--           usuário system
-- Motivo: reunir a evidência do V$SQL e dos eventos de espera
-- =============================================================

-- =============================================================
-- Bloco A: execuções, leituras de bloco e tempo de cada UPDATE
-- =============================================================
SELECT
    sql_id,
    executions,
    rows_processed,
    buffer_gets,
    ROUND(cpu_time / 1000000, 2) AS cpu_s,
    ROUND(elapsed_time / 1000000, 2) AS elapsed_s,
    SUBSTR(sql_text, 1, 70) AS sql_text
FROM v$sql
WHERE UPPER(sql_text) LIKE 'UPDATE EMPLOYEES_LAB%'
ORDER BY elapsed_time DESC;

-- =============================================================
-- Bloco B: principais eventos de espera da instância
-- =============================================================
SELECT
    event,
    wait_class,
    total_waits,
    ROUND(time_waited_micro / 1000000, 2) AS segundos
FROM v$system_event
WHERE wait_class <> 'Idle'
ORDER BY time_waited_micro DESC
FETCH FIRST 5 ROWS ONLY;
