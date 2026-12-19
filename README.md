# Caso Prático: Tuning de PL/SQL com BULK COLLECT e FORALL

**Autor:** Rômulo Leite Brito

**Data:** 18/12/2026

**Objetivo:** Medir, com evidências numéricas, a diferença entre atualizar 100.000 registros linha a linha (anti-padrão) e em massa (BULK COLLECT + FORALL) e, principalmente, identificar com dados onde o tempo realmente estava sendo gasto.

---

## Resumo

| Métrica | Versão ingênua | Versão otimizada | Melhoria |
|---|---|---|---|
| Tempo total (s), média por execução | 0,74 | 0,33 | 55% |
| Execuções do UPDATE no V$SQL | 300.000 | 300 | 99,9% |
| BUFFER_GETS | 908.207 | 617.852 | 32% |

Resultado final, após corrigir um gargalo de ambiente (redo logs de 20 MB). Os valores de V$SQL são a soma de 3 rodadas.

A primeira medição **não** mostrou ganho algum: as duas versões levaram cerca de 6 s. A causa não era o PL/SQL, e sim a espera por troca de redo log. A seção 8 conta como isso foi descoberto.

## 1. Problema

Uma procedure de atualização salarial em massa precisa processar 100.000 registros. A hipótese inicial é que o custo vem das trocas de contexto entre o motor PL/SQL e o motor SQL (um `UPDATE` por linha), e que o processamento em massa reduz esse custo.

## 2. Ambiente

- Oracle Database XE 21c em container Docker (imagem `gvenzl/oracle-xe:21`)
- Docker Desktop no Windows; conexão pelo SQL Developer (porta 1522 do host, serviço `XEPDB1`)
- Usuário dedicado ao laboratório: `lab_tuning`
- Tabela `employees_lab` com 100.000 linhas

## 3. Preparação do ambiente

`.env` (não vai para o repositório; use um `.env.example` sem as senhas reais):

```
ORACLE_PASSWORD=<senha do SYS/SYSTEM>
APP_USER_PASSWORD=<senha do lab_tuning>
```

`docker-compose.yml`:

```yaml
services:
  oracle:
    image: gvenzl/oracle-xe:21
    container_name: oracle-xe-lab
    ports:
      - "1522:1521"
    environment:
      ORACLE_PASSWORD: ${ORACLE_PASSWORD}
      APP_USER: lab_tuning
      APP_USER_PASSWORD: ${APP_USER_PASSWORD}
    volumes:
      - oracle-data:/opt/oracle/oradata
    healthcheck:
      test: ["CMD", "healthcheck.sh"]
      interval: 30s
      timeout: 10s
      retries: 20

volumes:
  oracle-data:
```

```powershell
docker compose up -d
docker compose logs -f oracle
```

## 4. Criação da tabela e carga de dados

`scripts/01_setup_table.sql`:

```sql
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
```

### Decisão de projeto: processar as 100.000 linhas

A primeira ideia era filtrar por departamento e status. Pelos dados, esse filtro atinge só 6.666 linhas (o `COUNT` de conferência em `02_conferencia.sql` mostrou isso). Além disso, a versão otimizada do roteiro original tinha um `IF salary < 35000` que a versão ingênua não tinha, o que faria as duas executarem trabalhos diferentes (6.666 linhas contra 304). Para a comparação ser justa e coerente com o título do caso, as duas versões atualizam **todas as 100.000 linhas** com a mesma regra (+10%).

## 5. Versão ingênua (anti-padrão)

`scripts/03_proc_naive.sql`:

```sql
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
```

Cada iteração do `FOR` dispara um `UPDATE` separado, com uma troca de contexto entre o PL/SQL e o SQL por linha.

## 6. Versão otimizada (BULK COLLECT + FORALL)

`scripts/04_proc_bulk.sql`:

```sql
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
```

O `BULK COLLECT` busca 1.000 linhas por chamada; o `FORALL` envia essas 1.000 atualizações ao motor SQL de uma vez. O `LIMIT` controla o uso de memória (PGA).

## 7. Metodologia de medição

`scripts/05_benchmark.sql` executa 3 rodadas, alternando as duas versões. Antes de cada execução os salários voltam ao valor inicial (`3000 + id * 7`), para que as duas partam dos mesmos dados. Depois de cada execução, a soma dos salários é conferida: foi **idêntica em todas as 12 execuções** (`38.830.385.000`), o que mostra que as duas versões fazem exatamente o mesmo trabalho.

```sql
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
```

## 8. Investigação: a primeira medição contradisse a hipótese

### 8.1 Primeira medição (ambiente com a configuração padrão)

| Rodada | Ingênua | Em massa |
|---|---|---|
| 1 | 3,93 s | 5,92 s |
| 2 | 6,08 s | 5,98 s |
| 3 | 6,10 s | 5,98 s |

A versão em massa não foi mais rápida. Em vez de ajustar o teste para obter o resultado esperado, o passo seguinte foi medir onde o tempo estava indo.

### 8.2 Evidência no V$SQL

Concedido o acesso de leitura ao dicionário (`GRANT SELECT_CATALOG_ROLE TO lab_tuning`, em ambiente local de laboratório), a consulta de `scripts/06_evidencias.sql` mostrou:

| Versão | Execuções | Buffer gets | CPU (s) | Tempo total (s) |
|---|---|---|---|---|
| Ingênua | 300.000 | 909.435 | 2,95 | 14,48 |
| Em massa | 300 | 618.301 | 1,94 | 17,70 |

O efeito do BULK aparecia na CPU (cerca de 34% menos) e nas leituras de bloco (cerca de 32% menos), mas o tempo total era de 5 a 9 vezes a CPU: o banco passava a maior parte do tempo **esperando**, e a espera era a mesma para as duas versões.

### 8.3 Eventos de espera

| Evento | Classe | Esperas | Segundos |
|---|---|---|---|
| log file switch (checkpoint incomplete) | Configuration | 46 | 57,24 |
| log file switch completion | Configuration | 25 | 2,46 |
| db file sequential read | User I/O | 3.028 | 1,10 |

Cerca de 60 dos aproximadamente 70 segundos acumulados eram espera por troca de redo log.

### 8.4 Causa

O banco tinha apenas **2 grupos de redo de 20 MB**. Um `UPDATE` de 100.000 linhas gera redo suficiente para encher um arquivo desses em poucos segundos. Para reutilizar um grupo, o Oracle precisa que o checkpoint termine; como as alterações enchiam os logs mais rápido do que o checkpoint os liberava, as sessões ficavam paradas. Esse custo comum às duas versões escondia o efeito do processamento em massa.

### 8.5 Correção

Criação de 3 grupos de 512 MB e remoção dos de 20 MB. Executado na conexão de administração do container (serviço `XE`, não `XEPDB1`), **um bloco por vez**:

```sql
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
```

Depois da correção, o container foi reiniciado para zerar as estatísticas acumuladas e o benchmark foi repetido.

## 9. Resultados

### 9.1 Tempo medido (`05_benchmark.sql`)

| Rodada | Ingênua | Em massa |
|---|---|---|
| 1 | 0,62 s | 0,31 s |
| 2 | 0,82 s | 0,38 s |
| 3 | 0,79 s | 0,31 s |
| **Média** | **0,74 s** | **0,33 s** |

A versão em massa levou cerca de 55% menos tempo (cerca de 2,2 vezes mais rápida). Corrigir os redo logs, por si só, reduziu o tempo das duas versões de cerca de 6 s para menos de 1 s.

### 9.2 V$SQL (3 rodadas somadas)

| Versão | Execuções | Linhas | Buffer gets | CPU (s) | Tempo total (s) |
|---|---|---|---|---|---|
| Ingênua | 300.000 | 300.000 | 908.207 | 1,44 | 1,42 |
| Em massa | 300 | 300.000 | 617.852 | 0,88 | 0,91 |

Agora o tempo total é praticamente igual à CPU: a espera desapareceu. Cada execução do `FORALL` processou 1.000 linhas.

### 9.3 Eventos de espera depois da correção

Os eventos `log file switch` saíram do topo. As cinco maiores esperas somam menos de 2,5 s (leituras de disco, `resmgr:cpu quantum` e outras pequenas).

### 9.4 Custo das trocas de contexto

Comparando o tempo medido no benchmark com o tempo gasto dentro do SQL, a estimativa por diferença é de cerca de 0,8 s fora do SQL na versão ingênua (2,23 s medidos contra 1,42 s no SQL) e cerca de 0,1 s na versão em massa (1,00 s contra 0,91 s). Essa diferença corresponde, em boa parte, ao vai-e-volta entre PL/SQL e SQL que o processamento em massa elimina.

## 10. Evidências

Os prints abaixo são de uma nova medição, feita em 19/12/2026 depois de reiniciar o container. Os valores absolutos diferem um pouco dos da seção 9, porque os tempos variam entre execuções, mas a proporção se mantém.

| Item | Medição da seção 9 | Medição dos prints |
|---|---|---|
| Média da versão ingênua | 0,74 s | 0,84 s |
| Média da versão em massa | 0,33 s | 0,35 s |
| Redução de tempo | cerca de 55% | cerca de 58% |
| Buffer gets (ingênua / em massa) | 908.207 / 617.852 | 908.384 / 617.766 |

### 10.1 Container saudável

![Container oracle-xe-lab com status healthy](evidencias/01_container_saudavel.png)

O container `oracle-xe-lab` (imagem `gvenzl/oracle-xe:21`) com status `healthy`, na porta 1522 do host.

### 10.2 Conferência dos dados

![Resultado da conferência da tabela](evidencias/02_conferencia_100000.png)

A tabela `employees_lab` tem 100.000 linhas, salário mínimo de 3.007 e máximo de 703.000. O filtro antigo (departamento 10 e status ativo) atingiria só 6.666 linhas, o que justifica a decisão de processar todas.

### 10.3 Benchmark

![Saída do benchmark com 3 rodadas](evidencias/03_benchmark_final.png)

Três rodadas, alternando as versões. A soma dos salários é idêntica nas seis execuções (`38830385000`). Médias: 0,84 s na ingênua e 0,35 s na em massa.

### 10.4 V$SQL

![Consulta ao V$SQL depois da correção](evidencias/04_vsql_depois.png)

A versão ingênua teve 300.000 execuções do `UPDATE`; a em massa, 300. A em massa fez cerca de 32% menos leituras de bloco e cerca de 45% menos CPU (0,91 s contra 1,64 s). A primeira linha é o `UPDATE` do `reset_dados`, que restaura os salários entre as rodadas e não entra no tempo medido.

### 10.5 Eventos de espera

![Principais eventos de espera depois da correção](evidencias/05_esperas_depois.png)

Nenhum evento `log file switch` entre as cinco maiores esperas, que somam menos de 2 s. Antes da correção, só o `log file switch (checkpoint incomplete)` chegava a 57,24 s (seção 8.3).

### 10.6 Redo logs depois da correção

![Grupos de redo log depois da correção](evidencias/06_redo_logs_final.png)

Três grupos de 512 MB (3, 4 e 5), sem sobra dos grupos de 20 MB. A consulta foi executada na raiz do container, pelo SQL*Plus.

## 11. Aprendizado

- O processamento em massa funcionou como esperado: mil vezes menos execuções, cerca de 32% menos leituras de bloco, cerca de 39% menos CPU e cerca de 55% menos tempo total.
- A primeira medição não mostrou nada disso, porque um gargalo de ambiente (redo logs pequenos) dominava o tempo e era igual para as duas versões. Sem olhar os eventos de espera, a conclusão errada teria sido "o BULK COLLECT não ajuda".
- Aplicar uma técnica de otimização não basta: é preciso medir, conferir se as versões fazem o mesmo trabalho e investigar quando o resultado contradiz a hipótese.

### Limitações

- Três rodadas por versão e resolução de 10 ms do `DBMS_UTILITY.GET_TIME`.
- Um único ambiente (Oracle XE em Docker no Windows); os valores absolutos mudam em outros ambientes.
- A estimativa do custo das trocas de contexto é indireta (por diferença).

## 12. Como reproduzir

1. Criar o `.env` (a partir do `.env.example`) e subir o container: `docker compose up -d`.
2. Conectar como `system` ao serviço `XE` e aplicar a correção de redo logs (`scripts/00_admin_redo.sql`, um bloco por vez). Uma instalação nova do container vem com os redo logs pequenos.
3. Conectar como `lab_tuning` ao serviço `XEPDB1` e rodar, em ordem: `01_setup_table.sql`, `03_proc_naive.sql`, `04_proc_bulk.sql` e `05_benchmark.sql`.
4. Coletar a evidência com `06_evidencias.sql` (requer `GRANT SELECT_CATALOG_ROLE TO lab_tuning`, concedido por `system` no serviço `XEPDB1`).

### Estrutura do repositório

```
plsql-tuning-lab/
  docker-compose.yml
  .env.example
  .gitignore
  README.md
  evidencias/
    01_container_saudavel.png
    02_conferencia_100000.png
    03_benchmark_final.png
    04_vsql_depois.png
    05_esperas_depois.png
    06_redo_logs_final.png
  scripts/
    00_admin_redo.sql
    01_setup_table.sql
    02_conferencia.sql
    03_proc_naive.sql
    04_proc_bulk.sql
    05_benchmark.sql
    06_evidencias.sql
```
