-- =============================================================
-- 00_admin_redo.sql
-- Conexão: usuário system, serviço XE (a raiz do container, não o XEPDB1)
-- Execução: um bloco por vez (selecione o bloco e use F5)
-- Motivo: o container vem com 2 grupos de redo de 20 MB, pequenos demais
--         para o UPDATE de 100.000 linhas. O banco ficava parado esperando
--         a troca de arquivo (evento "log file switch").
-- =============================================================

-- =============================================================
-- Bloco A: criar 3 grupos novos de 512 MB
-- =============================================================
ALTER DATABASE ADD LOGFILE GROUP 3 ('/opt/oracle/oradata/XE/redo03.log') SIZE 512M;

ALTER DATABASE ADD LOGFILE GROUP 4 ('/opt/oracle/oradata/XE/redo04.log') SIZE 512M;

ALTER DATABASE ADD LOGFILE GROUP 5 ('/opt/oracle/oradata/XE/redo05.log') SIZE 512M;

-- =============================================================
-- Bloco B: sair dos grupos antigos
-- Repita até os grupos 1 e 2 ficarem INACTIVE; às vezes é preciso rodar
-- mais de uma vez.
-- =============================================================
ALTER SYSTEM SWITCH LOGFILE;

ALTER SYSTEM CHECKPOINT;

SELECT
    group#,

    ROUND(bytes / 1024 / 1024) AS mb,

    status

FROM v$log
ORDER BY group#;

-- =============================================================
-- Bloco C: apagar os grupos pequenos (só com 1 e 2 INACTIVE)
-- =============================================================
ALTER DATABASE DROP LOGFILE GROUP 1;

ALTER DATABASE DROP LOGFILE GROUP 2;

-- =============================================================
-- Bloco D: conferência final
-- Esperado: só os grupos 3, 4 e 5, de 512 MB cada
-- =============================================================
SELECT
    group#,

    ROUND(bytes / 1024 / 1024) AS mb,

    status

FROM v$log
ORDER BY group#;
