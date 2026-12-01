-- =====================================================================
-- 02_data_warehouse.sql
-- Modelo multidimensional (Star Schema) de Remuneração de RH.
-- Fato: dw.f_remuneracao  — granularidade: uma linha por alteração de
--       remuneração de um funcionário (BusinessEntityID + RateChangeDate).
-- Dimensões: dw.d_funcionario, dw.d_departamento, dw.d_turno, dw.d_calendario.
-- Script idempotente.
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS dw;

-- ---------------------------------------------------------------------
-- Dimensão Calendário (chave inteligente AAAAMMDD)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dw.d_calendario (
    sk_data          INT          PRIMARY KEY,
    data_completa    DATE         NOT NULL UNIQUE,
    ano              SMALLINT     NOT NULL,
    semestre         SMALLINT     NOT NULL,
    trimestre        SMALLINT     NOT NULL,
    mes              SMALLINT     NOT NULL,
    nome_mes         VARCHAR(20)  NOT NULL,
    dia              SMALLINT     NOT NULL,
    dia_semana       SMALLINT     NOT NULL,
    nome_dia_semana  VARCHAR(20)  NOT NULL,
    fim_de_semana    BOOLEAN      NOT NULL
);

-- ---------------------------------------------------------------------
-- Dimensão Departamento (SCD tipo 1)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dw.d_departamento (
    sk_departamento  SERIAL       PRIMARY KEY,
    department_id    INT          NOT NULL UNIQUE,
    nome             VARCHAR(50)  NOT NULL,
    grupo            VARCHAR(50)  NOT NULL,
    data_carga       TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- Dimensão Turno (SCD tipo 1)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dw.d_turno (
    sk_turno         SERIAL       PRIMARY KEY,
    shift_id         INT          NOT NULL UNIQUE,
    nome             VARCHAR(50)  NOT NULL,
    hora_inicio      TIME,
    hora_fim         TIME,
    data_carga       TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- Dimensão Funcionário (SCD tipo 1)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dw.d_funcionario (
    sk_funcionario         SERIAL       PRIMARY KEY,
    business_entity_id     INT          NOT NULL UNIQUE,
    nome_completo          VARCHAR(160) NOT NULL,
    login                  VARCHAR(256) NOT NULL,
    cargo                  VARCHAR(50)  NOT NULL,
    nivel_organizacional   SMALLINT     NOT NULL,
    genero                 VARCHAR(10)  NOT NULL,
    estado_civil           VARCHAR(10)  NOT NULL,
    data_nascimento        DATE         NOT NULL,
    data_admissao          DATE         NOT NULL,
    assalariado            BOOLEAN      NOT NULL,
    ativo                  BOOLEAN      NOT NULL,
    horas_ferias           SMALLINT     NOT NULL,
    horas_licenca_medica   SMALLINT     NOT NULL,
    data_carga             TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- Membros "Não informado" para preservar a integridade referencial
INSERT INTO dw.d_departamento (sk_departamento, department_id, nome, grupo)
VALUES (-1, -1, 'Não informado', 'Não informado')
ON CONFLICT (sk_departamento) DO NOTHING;

INSERT INTO dw.d_turno (sk_turno, shift_id, nome, hora_inicio, hora_fim)
VALUES (-1, -1, 'Não informado', NULL, NULL)
ON CONFLICT (sk_turno) DO NOTHING;

-- ---------------------------------------------------------------------
-- Fato Remuneração
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dw.f_remuneracao (
    sk_remuneracao          SERIAL        PRIMARY KEY,
    sk_funcionario          INT           NOT NULL REFERENCES dw.d_funcionario (sk_funcionario),
    sk_departamento         INT           NOT NULL REFERENCES dw.d_departamento (sk_departamento),
    sk_turno                INT           NOT NULL REFERENCES dw.d_turno (sk_turno),
    sk_data_alteracao       INT           NOT NULL REFERENCES dw.d_calendario (sk_data),
    -- chave natural (dimensão degenerada) que garante a granularidade
    business_entity_id      INT           NOT NULL,
    data_alteracao          TIMESTAMP     NOT NULL,
    frequencia_pagamento    SMALLINT      NOT NULL,
    -- medidas
    valor_hora              NUMERIC(19,4) NOT NULL,
    valor_hora_anterior     NUMERIC(19,4),
    variacao_percentual     NUMERIC(9,4),
    salario_anual_estimado  NUMERIC(19,2) NOT NULL,
    eh_reajuste             SMALLINT      NOT NULL,
    data_modificacao        TIMESTAMP     NOT NULL,
    data_carga              TIMESTAMPTZ   NOT NULL DEFAULT now(),
    CONSTRAINT uq_f_remuneracao_granularidade UNIQUE (business_entity_id, data_alteracao)
);

CREATE INDEX IF NOT EXISTS ix_f_rem_funcionario  ON dw.f_remuneracao (sk_funcionario);
CREATE INDEX IF NOT EXISTS ix_f_rem_departamento ON dw.f_remuneracao (sk_departamento);
CREATE INDEX IF NOT EXISTS ix_f_rem_turno        ON dw.f_remuneracao (sk_turno);
CREATE INDEX IF NOT EXISTS ix_f_rem_data         ON dw.f_remuneracao (sk_data_alteracao);
