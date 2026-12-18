-- =============================================================
-- 05_benchmark.sql
-- Conexão: usuário lab_tuning, serviço XEPDB1 (conexão LAB_TUNING_DOCKER)
-- Execução: script inteiro, com F5, uma vez só. Leva alguns segundos. Exige os
--           scripts 01, 03 e 04 já executados
-- Motivo: comparar as duas versões em 3 rodadas. Os salários voltam ao valor
--         inicial antes de cada execução, e a soma dos salários confirma que
--         as duas fazem o mesmo trabalho.
-- =============================================================

-- =============================================================
-- Bloco A: benchmark em 3 rodadas
-- =============================================================
SET SERVEROUTPUT ON

DECLARE
    t1     PLS_INTEGER;
    t2     PLS_INTEGER;
    l_soma NUMBER;

    PROCEDURE reset_dados IS
    BEGIN
        UPDATE employees_lab
        SET salary = 3000 + (employee_id * 7);

        COMMIT;
    END reset_dados;
BEGIN
    FOR rodada IN 1 .. 3 LOOP
        -- Versão ingênua
        reset_dados;
        t1 := DBMS_UTILITY.GET_TIME;
        apply_raise_naive;
        t2 := DBMS_UTILITY.GET_TIME;

        SELECT SUM(salary) INTO l_soma FROM employees_lab;

        DBMS_OUTPUT.PUT_LINE(
            'Rodada ' || rodada || ' NAIVE: ' || ((t2 - t1) / 100)
            || ' s | soma = ' || l_soma
        );

        -- Versão otimizada
        reset_dados;
        t1 := DBMS_UTILITY.GET_TIME;
        apply_raise_bulk;
        t2 := DBMS_UTILITY.GET_TIME;

        SELECT SUM(salary) INTO l_soma FROM employees_lab;

        DBMS_OUTPUT.PUT_LINE(
            'Rodada ' || rodada || ' BULK:  ' || ((t2 - t1) / 100)
            || ' s | soma = ' || l_soma
        );
    END LOOP;

    reset_dados;
END;
/
