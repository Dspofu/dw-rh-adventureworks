-- Preenche o calendário cobrindo todas as datas de alteração salarial da staging
-- até a data corrente. Datas já existentes são ignoradas (carga incremental).
WITH limites AS (
    SELECT LEAST(MIN(rate_change_date)::date, CURRENT_DATE)  AS inicio,
           GREATEST(MAX(rate_change_date)::date, CURRENT_DATE) AS fim
    FROM stg.employee_pay_history
),
datas AS (
    SELECT gs::date AS d
    FROM limites, generate_series(limites.inicio, limites.fim, interval '1 day') AS gs
    WHERE limites.inicio IS NOT NULL
),
up AS (
    INSERT INTO dw.d_calendario (sk_data, data_completa, ano, semestre, trimestre, mes,
                                 nome_mes, dia, dia_semana, nome_dia_semana, fim_de_semana)
    SELECT TO_CHAR(d, 'YYYYMMDD')::int,
           d,
           EXTRACT(YEAR FROM d),
           CASE WHEN EXTRACT(MONTH FROM d) <= 6 THEN 1 ELSE 2 END,
           EXTRACT(QUARTER FROM d),
           EXTRACT(MONTH FROM d),
           (ARRAY['Janeiro','Fevereiro','Março','Abril','Maio','Junho','Julho',
                  'Agosto','Setembro','Outubro','Novembro','Dezembro'])[EXTRACT(MONTH FROM d)::int],
           EXTRACT(DAY FROM d),
           EXTRACT(ISODOW FROM d),
           (ARRAY['Segunda-feira','Terça-feira','Quarta-feira','Quinta-feira',
                  'Sexta-feira','Sábado','Domingo'])[EXTRACT(ISODOW FROM d)::int],
           EXTRACT(ISODOW FROM d) IN (6, 7)
    FROM datas
    ON CONFLICT (sk_data) DO NOTHING
    RETURNING 1
)
SELECT COUNT(*) AS inseridos, 0 AS alterados FROM up;
