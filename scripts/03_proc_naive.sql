-- =============================================================
-- 03_proc_naive.sql
-- Conexão: usuário lab_tuning, serviço XEPDB1 (conexão LAB_TUNING_DOCKER)
-- Execução: script inteiro, com F5. Só cria a procedure; quem executa é o
--           benchmark
-- Motivo: versão ingênua, do jeito mais comum de começar: um UPDATE para cada
--         linha. Serve de ponto de comparação.
-- =============================================================

-- =============================================================
-- Bloco A: criar a procedure apply_raise_naive
-- =============================================================
CREATE OR REPLACE PROCEDURE apply_raise_naive IS
    CURSOR c_emp IS
        SELECT
            employee_id,

            salary

        FROM employees_lab;
BEGIN
    FOR rec IN c_emp LOOP
        UPDATE employees_lab
        SET salary = salary * 1.10
        WHERE employee_id = rec.employee_id;
    END LOOP;

    COMMIT;
END apply_raise_naive;
/
