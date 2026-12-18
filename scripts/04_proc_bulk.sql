-- =============================================================
-- 04_proc_bulk.sql
-- Conexão: usuário lab_tuning, serviço XEPDB1 (conexão LAB_TUNING_DOCKER)
-- Execução: script inteiro, com F5. Só cria a procedure; quem executa é o
--           benchmark
-- Motivo: versão otimizada. Busca as linhas em lotes de 1.000 (BULK COLLECT)
--         e envia cada lote ao SQL de uma só vez (FORALL).
-- =============================================================

-- =============================================================
-- Bloco A: criar a procedure apply_raise_bulk
-- =============================================================
CREATE OR REPLACE PROCEDURE apply_raise_bulk IS
    CURSOR c_emp IS
        SELECT
            employee_id,

            salary

        FROM employees_lab;

    TYPE t_emp_tab IS TABLE OF c_emp%ROWTYPE;
    l_employees  t_emp_tab;

    c_batch_size CONSTANT PLS_INTEGER := 1000;
BEGIN
    OPEN c_emp;

    LOOP
        FETCH c_emp BULK COLLECT INTO l_employees LIMIT c_batch_size;
        EXIT WHEN l_employees.COUNT = 0;

        FOR i IN 1 .. l_employees.COUNT LOOP
            l_employees(i).salary := l_employees(i).salary * 1.10;
        END LOOP;

        FORALL i IN 1 .. l_employees.COUNT
            UPDATE employees_lab
            SET salary = l_employees(i).salary
            WHERE employee_id = l_employees(i).employee_id;
    END LOOP;

    CLOSE c_emp;

    COMMIT;
END apply_raise_bulk;
/
