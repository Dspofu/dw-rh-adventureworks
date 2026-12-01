-- =====================================================================
-- 01_staging_etl.sql
-- Camada de staging (espelho das tabelas OLTP de RH) e tabelas de
-- controle da ETL incremental. Script idempotente.
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS etl;

-- ---------------------------------------------------------------------
-- Staging: mesmas chaves naturais da origem. A coluna _atualizado_em
-- registra quando a linha foi inserida/alterada na staging e é usada
-- para propagar ao DW apenas o que mudou.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS stg.department (
    department_id   SMALLINT     PRIMARY KEY,
    name            VARCHAR(50)  NOT NULL,
    group_name      VARCHAR(50)  NOT NULL,
    modified_date   TIMESTAMP    NOT NULL,
    _atualizado_em  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS stg.shift (
    shift_id        SMALLINT     PRIMARY KEY,
    name            VARCHAR(50)  NOT NULL,
    start_time      TIME         NOT NULL,
    end_time        TIME         NOT NULL,
    modified_date   TIMESTAMP    NOT NULL,
    _atualizado_em  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS stg.employee (
    business_entity_id  INT          PRIMARY KEY,
    login_id            VARCHAR(256) NOT NULL,
    job_title           VARCHAR(50)  NOT NULL,
    organization_level  SMALLINT,
    birth_date          DATE         NOT NULL,
    marital_status      CHAR(1)      NOT NULL,
    gender              CHAR(1)      NOT NULL,
    hire_date           DATE         NOT NULL,
    salaried_flag       BOOLEAN      NOT NULL,
    vacation_hours      SMALLINT     NOT NULL,
    sick_leave_hours    SMALLINT     NOT NULL,
    current_flag        BOOLEAN      NOT NULL,
    modified_date       TIMESTAMP    NOT NULL,
    _atualizado_em      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS stg.person (
    business_entity_id  INT          PRIMARY KEY,
    first_name          VARCHAR(50)  NOT NULL,
    middle_name         VARCHAR(50),
    last_name           VARCHAR(50)  NOT NULL,
    modified_date       TIMESTAMP    NOT NULL,
    _atualizado_em      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS stg.employee_department_history (
    business_entity_id  INT          NOT NULL,
    department_id       SMALLINT     NOT NULL,
    shift_id            SMALLINT     NOT NULL,
    start_date          DATE         NOT NULL,
    end_date            DATE,
    modified_date       TIMESTAMP    NOT NULL,
    _atualizado_em      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    PRIMARY KEY (business_entity_id, start_date, department_id, shift_id)
);

CREATE TABLE IF NOT EXISTS stg.employee_pay_history (
    business_entity_id  INT           NOT NULL,
    rate_change_date    TIMESTAMP     NOT NULL,
    rate                NUMERIC(19,4) NOT NULL,
    pay_frequency       SMALLINT      NOT NULL,
    modified_date       TIMESTAMP     NOT NULL,
    _atualizado_em      TIMESTAMPTZ   NOT NULL DEFAULT now(),
    PRIMARY KEY (business_entity_id, rate_change_date)
);

-- ---------------------------------------------------------------------
-- Controle da ETL
-- ---------------------------------------------------------------------
-- Marca d'água (watermark) por tabela de origem ou por tabela do DW.
CREATE TABLE IF NOT EXISTS etl.watermark (
    tabela            VARCHAR(100) PRIMARY KEY,
    ultimo_watermark  TIMESTAMP    NOT NULL,
    atualizado_em     TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- Log de cada extração (janela usada, linhas lidas e alteradas).
CREATE TABLE IF NOT EXISTS etl.extraction_log (
    id               BIGSERIAL    PRIMARY KEY,
    run_id           VARCHAR(250) NOT NULL,
    tabela_origem    VARCHAR(100) NOT NULL,
    janela_inicio    TIMESTAMP,
    janela_fim       TIMESTAMP    NOT NULL,
    linhas_lidas     INT          NOT NULL,
    linhas_inseridas INT          NOT NULL,
    linhas_alteradas INT          NOT NULL,
    executado_em     TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- Log de cada carga no DW (dimensões e fato).
CREATE TABLE IF NOT EXISTS etl.load_log (
    id                BIGSERIAL    PRIMARY KEY,
    run_id            VARCHAR(250) NOT NULL,
    tabela_destino    VARCHAR(100) NOT NULL,
    linhas_inseridas  INT          NOT NULL,
    linhas_alteradas  INT          NOT NULL,
    executado_em      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- Resultado de cada execução dos indicadores (evidência e histórico).
CREATE TABLE IF NOT EXISTS etl.kpi_resultado (
    id            BIGSERIAL    PRIMARY KEY,
    run_id        VARCHAR(250) NOT NULL,
    kpi_numero    SMALLINT     NOT NULL,
    kpi_titulo    VARCHAR(200) NOT NULL,
    resultado     JSONB        NOT NULL,
    calculado_em  TIMESTAMPTZ  NOT NULL DEFAULT now()
);
