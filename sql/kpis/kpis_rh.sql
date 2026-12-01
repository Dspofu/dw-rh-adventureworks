-- =====================================================================
-- kpis_rh.sql — 10 indicadores de RH calculados sobre o Star Schema
-- "Remuneração vigente" = última linha da fato por funcionário
-- (DISTINCT ON ordenado pela data de alteração mais recente).
-- Salário anual estimado = valor-hora x 2.080 h (40 h/semana x 52 semanas).
-- Cada bloco começa com "-- KPI n: título" (lido pela tarefa calcular_kpis).
-- =====================================================================

-- KPI 1: Quadro de funcionários ativos
-- Objetivo: dimensionar a força de trabalho atual e a parcela assalariada.
SELECT COUNT(*)                                          AS funcionarios_ativos,
       COUNT(*) FILTER (WHERE d.assalariado)             AS assalariados,
       COUNT(*) FILTER (WHERE NOT d.assalariado)         AS horistas,
       ROUND(100.0 * COUNT(*) FILTER (WHERE d.assalariado) / NULLIF(COUNT(*), 0), 2) AS perc_assalariados
FROM (SELECT DISTINCT sk_funcionario FROM dw.f_remuneracao) f
JOIN dw.d_funcionario d USING (sk_funcionario)
WHERE d.ativo;

-- KPI 2: Custo anual estimado da folha
-- Objetivo: estimar o custo anual da remuneração vigente dos funcionários ativos.
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
)
SELECT SUM(v.salario_anual_estimado)            AS folha_anual_estimada,
       ROUND(AVG(v.salario_anual_estimado), 2)  AS salario_anual_medio,
       ROUND(AVG(v.valor_hora), 2)              AS valor_hora_medio
FROM vigente v
JOIN dw.d_funcionario d USING (sk_funcionario)
WHERE d.ativo;

-- KPI 3: Valor-hora médio vigente por departamento
-- Objetivo: comparar o nível de remuneração e o quadro entre departamentos.
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
)
SELECT dp.grupo, dp.nome AS departamento,
       COUNT(*)                     AS funcionarios,
       ROUND(AVG(v.valor_hora), 2)  AS valor_hora_medio,
       SUM(v.salario_anual_estimado) AS folha_anual_estimada
FROM vigente v
JOIN dw.d_departamento dp USING (sk_departamento)
JOIN dw.d_funcionario d   USING (sk_funcionario)
WHERE d.ativo
GROUP BY dp.grupo, dp.nome
ORDER BY valor_hora_medio DESC, dp.nome;

-- KPI 4: Equidade salarial por gênero e nível organizacional
-- Objetivo: identificar diferenças de remuneração entre gêneros no mesmo nível hierárquico.
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
),
base AS (
    SELECT d.nivel_organizacional, d.genero, v.valor_hora
    FROM vigente v JOIN dw.d_funcionario d USING (sk_funcionario)
    WHERE d.ativo
)
SELECT nivel_organizacional,
       COUNT(*) FILTER (WHERE genero = 'Feminino')                    AS qtd_feminino,
       COUNT(*) FILTER (WHERE genero = 'Masculino')                   AS qtd_masculino,
       ROUND(AVG(valor_hora) FILTER (WHERE genero = 'Feminino'), 2)   AS valor_hora_feminino,
       ROUND(AVG(valor_hora) FILTER (WHERE genero = 'Masculino'), 2)  AS valor_hora_masculino,
       ROUND(100 * (AVG(valor_hora) FILTER (WHERE genero = 'Feminino')
              / NULLIF(AVG(valor_hora) FILTER (WHERE genero = 'Masculino'), 0) - 1), 2) AS diferenca_perc_fem_vs_masc
FROM base
GROUP BY nivel_organizacional
ORDER BY nivel_organizacional;

-- KPI 5: Distribuição do quadro por turno
-- Objetivo: verificar como os funcionários ativos se distribuem entre os turnos de trabalho.
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
)
SELECT t.nome AS turno, t.hora_inicio, t.hora_fim,
       COUNT(*) AS funcionarios,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS perc_quadro,
       ROUND(AVG(v.valor_hora), 2) AS valor_hora_medio
FROM vigente v
JOIN dw.d_turno t       USING (sk_turno)
JOIN dw.d_funcionario d USING (sk_funcionario)
WHERE d.ativo
GROUP BY t.nome, t.hora_inicio, t.hora_fim
ORDER BY funcionarios DESC;

-- KPI 6: Evolução anual de admissões e reajustes
-- Objetivo: acompanhar, por ano, os eventos de remuneração (admissões x reajustes) e o reajuste médio.
SELECT c.ano,
       COUNT(*)                                    AS eventos_remuneracao,
       COUNT(*) FILTER (WHERE f.eh_reajuste = 0)   AS registros_admissao,
       COUNT(*) FILTER (WHERE f.eh_reajuste = 1)   AS reajustes,
       ROUND(AVG(f.variacao_percentual) FILTER (WHERE f.eh_reajuste = 1), 2) AS reajuste_medio_perc
FROM dw.f_remuneracao f
JOIN dw.d_calendario c ON c.sk_data = f.sk_data_alteracao
GROUP BY c.ano
ORDER BY c.ano;

-- KPI 7: Taxa de funcionários reajustados por departamento
-- Objetivo: medir em quais departamentos os funcionários receberam ao menos um reajuste e o ganho médio acumulado.
WITH por_funcionario AS (
    SELECT DISTINCT ON (f.sk_funcionario)
           f.sk_funcionario, f.sk_departamento,
           MAX(f.eh_reajuste) OVER w AS teve_reajuste,
           FIRST_VALUE(f.valor_hora) OVER w AS valor_inicial,
           LAST_VALUE(f.valor_hora)  OVER w AS valor_atual
    FROM dw.f_remuneracao f
    WINDOW w AS (PARTITION BY f.sk_funcionario ORDER BY f.data_alteracao
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
    ORDER BY f.sk_funcionario, f.data_alteracao DESC
)
SELECT dp.nome AS departamento,
       COUNT(*) AS funcionarios,
       SUM(p.teve_reajuste) AS funcionarios_reajustados,
       ROUND(100.0 * SUM(p.teve_reajuste) / COUNT(*), 2) AS taxa_reajuste_perc,
       ROUND(AVG(100 * (p.valor_atual / p.valor_inicial - 1)) FILTER (WHERE p.teve_reajuste = 1), 2)
           AS ganho_medio_acumulado_perc
FROM por_funcionario p
JOIN dw.d_departamento dp USING (sk_departamento)
GROUP BY dp.nome
ORDER BY taxa_reajuste_perc DESC, dp.nome;

-- KPI 8: Tempo médio de casa por grupo de departamento
-- Objetivo: avaliar a retenção (anos desde a admissão) por grupo funcional.
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
)
SELECT dp.grupo,
       COUNT(*) AS funcionarios,
       ROUND(AVG(EXTRACT(EPOCH FROM AGE(CURRENT_DATE, d.data_admissao)) / 31557600)::numeric, 1) AS anos_medios_casa,
       MIN(d.data_admissao) AS admissao_mais_antiga,
       MAX(d.data_admissao) AS admissao_mais_recente
FROM vigente v
JOIN dw.d_funcionario d   USING (sk_funcionario)
JOIN dw.d_departamento dp USING (sk_departamento)
WHERE d.ativo
GROUP BY dp.grupo
ORDER BY anos_medios_casa DESC;

-- KPI 9: Saldo médio de férias e licença médica por nível organizacional
-- Objetivo: identificar níveis hierárquicos com acúmulo de horas de férias e licença (passivo trabalhista).
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
)
SELECT d.nivel_organizacional,
       COUNT(*) AS funcionarios,
       ROUND(AVG(d.horas_ferias), 1)          AS media_horas_ferias,
       ROUND(AVG(d.horas_licenca_medica), 1)  AS media_horas_licenca,
       ROUND(SUM(d.horas_ferias * v.valor_hora), 2) AS passivo_ferias_estimado
FROM vigente v
JOIN dw.d_funcionario d USING (sk_funcionario)
WHERE d.ativo
GROUP BY d.nivel_organizacional
ORDER BY d.nivel_organizacional;

-- KPI 10: Concentração da folha (curva de Pareto por decil salarial)
-- Objetivo: medir quanto da folha anual se concentra nos funcionários mais bem remunerados.
WITH vigente AS (
    SELECT DISTINCT ON (sk_funcionario) *
    FROM dw.f_remuneracao
    ORDER BY sk_funcionario, data_alteracao DESC
),
decis AS (
    SELECT v.salario_anual_estimado,
           NTILE(10) OVER (ORDER BY v.salario_anual_estimado DESC) AS decil
    FROM vigente v JOIN dw.d_funcionario d USING (sk_funcionario)
    WHERE d.ativo
)
SELECT decil,
       COUNT(*) AS funcionarios,
       ROUND(MIN(salario_anual_estimado), 2) AS menor_salario_anual,
       ROUND(MAX(salario_anual_estimado), 2) AS maior_salario_anual,
       ROUND(100 * SUM(salario_anual_estimado) / SUM(SUM(salario_anual_estimado)) OVER (), 2) AS perc_folha,
       ROUND(100 * SUM(SUM(salario_anual_estimado)) OVER (ORDER BY decil)
                 / SUM(SUM(salario_anual_estimado)) OVER (), 2) AS perc_folha_acumulado
FROM decis
GROUP BY decil
ORDER BY decil;
