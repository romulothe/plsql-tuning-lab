-- =============================================================
-- 01_setup_table.sql
-- Conexão: usuário lab_tuning, serviço XEPDB1 (conexão LAB_TUNING_DOCKER)
-- Execução: script inteiro, com F5. Pode ser repetido sempre que for preciso
--           voltar ao estado inicial
-- Motivo: montar a tabela employees_lab com 100.000 linhas, base de todo o
--         laboratório
-- =============================================================

-- =============================================================
-- Bloco A: apagar a tabela, se existir, para o script poder ser repetido
-- =============================================================
BEGIN
    EXECUTE IMMEDIATE 'DROP TABLE employees_lab PURGE';
EXCEPTION
    WHEN OTHERS THEN
        IF SQLCODE != -942 THEN
            RAISE;
        END IF;
END;
/

-- =============================================================
-- Bloco B: criar a tabela e carregar as 100.000 linhas
-- =============================================================
CREATE TABLE employees_lab (
    employee_id   NUMBER PRIMARY KEY,
    department_id NUMBER,
    salary        NUMBER,
    status        VARCHAR2(10)
);

INSERT INTO employees_lab (
    employee_id,
    department_id,
    salary,
    status
)
SELECT
    LEVEL,

    MOD(LEVEL, 10) + 1,

    3000 + (LEVEL * 7),

    CASE
        WHEN MOD(LEVEL, 3) = 0 THEN 'INACTIVE'
        ELSE 'ACTIVE'
    END

FROM dual
CONNECT BY LEVEL <= 100000;

COMMIT;

-- =============================================================
-- Bloco C: criar o índice e atualizar as estatísticas
-- =============================================================
CREATE INDEX idx_emp_dept ON employees_lab(department_id);

BEGIN
    DBMS_STATS.GATHER_TABLE_STATS(USER, 'EMPLOYEES_LAB');
END;
/
