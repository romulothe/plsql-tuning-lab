-- =============================================================
-- 02_conferencia.sql
-- Conexão: usuário lab_tuning, serviço XEPDB1 (conexão LAB_TUNING_DOCKER)
-- Execução: uma consulta, com Ctrl+Enter
-- Motivo: conferir os dados. No estado inicial, o esperado é 100000 linhas,
--         menor salário 3007 e maior salário 703000
-- =============================================================

-- =============================================================
-- Bloco A: conferência do estado inicial da tabela
-- =============================================================
SELECT
    COUNT(*) AS total_linhas,

    COUNT(CASE WHEN department_id = 10 AND status = 'ACTIVE' THEN 1 END) AS alvo_filtro_antigo,

    MIN(salary) AS menor_salario,

    MAX(salary) AS maior_salario

FROM employees_lab;
