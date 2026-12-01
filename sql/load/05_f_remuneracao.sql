-- Carga incremental da fato de remuneração.
-- Granularidade: 1 linha por alteração de remuneração (funcionário + RateChangeDate).
-- Reprocessa somente os funcionários cujo histórico salarial ou de departamento
-- mudou na staging desde a última carga (%(desde)s). O histórico completo desses
-- funcionários é relido para recalcular valor anterior e variação (LAG).
WITH afetados AS (
    SELECT business_entity_id FROM stg.employee_pay_history        WHERE _atualizado_em > %(desde)s
    UNION
    SELECT business_entity_id FROM stg.employee_department_history WHERE _atualizado_em > %(desde)s
),
historico AS (
    SELECT ph.business_entity_id,
           ph.rate_change_date,
           ph.rate,
           ph.pay_frequency,
           ph.modified_date,
           LAG(ph.rate) OVER (PARTITION BY ph.business_entity_id
                              ORDER BY ph.rate_change_date) AS rate_anterior
    FROM stg.employee_pay_history ph
    WHERE ph.business_entity_id IN (SELECT business_entity_id FROM afetados)
),
com_lotacao AS (
    -- Departamento/turno vigente na data da alteração: o último período iniciado
    -- até a data; se não houver, o primeiro período do funcionário.
    SELECT h.*,
           l.department_id,
           l.shift_id,
           GREATEST(h.modified_date, l.modified_date) AS data_modificacao
    FROM historico h
    LEFT JOIN LATERAL (
        SELECT edh.department_id, edh.shift_id, edh.modified_date
        FROM stg.employee_department_history edh
        WHERE edh.business_entity_id = h.business_entity_id
        ORDER BY (edh.start_date <= h.rate_change_date::date) DESC,
                 CASE WHEN edh.start_date <= h.rate_change_date::date THEN edh.start_date END DESC NULLS LAST,
                 edh.start_date
        LIMIT 1
    ) l ON TRUE
),
origem AS (
    SELECT f.sk_funcionario,
           COALESCE(dp.sk_departamento, -1)                         AS sk_departamento,
           COALESCE(t.sk_turno, -1)                                 AS sk_turno,
           TO_CHAR(c.rate_change_date, 'YYYYMMDD')::int             AS sk_data_alteracao,
           c.business_entity_id,
           c.rate_change_date                                       AS data_alteracao,
           c.pay_frequency                                          AS frequencia_pagamento,
           c.rate                                                   AS valor_hora,
           c.rate_anterior                                          AS valor_hora_anterior,
           ROUND((c.rate / NULLIF(c.rate_anterior, 0) - 1) * 100, 4) AS variacao_percentual,
           ROUND(c.rate * 2080, 2)                                  AS salario_anual_estimado,
           CASE WHEN c.rate_anterior IS NULL THEN 0 ELSE 1 END      AS eh_reajuste,
           c.data_modificacao
    FROM com_lotacao c
    JOIN dw.d_funcionario f   ON f.business_entity_id = c.business_entity_id
    LEFT JOIN dw.d_departamento dp ON dp.department_id = c.department_id
    LEFT JOIN dw.d_turno t    ON t.shift_id = c.shift_id
),
up AS (
    INSERT INTO dw.f_remuneracao AS f (sk_funcionario, sk_departamento, sk_turno,
        sk_data_alteracao, business_entity_id, data_alteracao, frequencia_pagamento,
        valor_hora, valor_hora_anterior, variacao_percentual, salario_anual_estimado,
        eh_reajuste, data_modificacao)
    SELECT * FROM origem
    ON CONFLICT (business_entity_id, data_alteracao) DO UPDATE
        SET sk_funcionario = EXCLUDED.sk_funcionario,
            sk_departamento = EXCLUDED.sk_departamento,
            sk_turno = EXCLUDED.sk_turno,
            sk_data_alteracao = EXCLUDED.sk_data_alteracao,
            frequencia_pagamento = EXCLUDED.frequencia_pagamento,
            valor_hora = EXCLUDED.valor_hora,
            valor_hora_anterior = EXCLUDED.valor_hora_anterior,
            variacao_percentual = EXCLUDED.variacao_percentual,
            salario_anual_estimado = EXCLUDED.salario_anual_estimado,
            eh_reajuste = EXCLUDED.eh_reajuste,
            data_modificacao = EXCLUDED.data_modificacao,
            data_carga = now()
        WHERE (f.sk_funcionario, f.sk_departamento, f.sk_turno, f.sk_data_alteracao,
               f.frequencia_pagamento, f.valor_hora, f.valor_hora_anterior,
               f.variacao_percentual, f.salario_anual_estimado, f.eh_reajuste, f.data_modificacao)
              IS DISTINCT FROM
              (EXCLUDED.sk_funcionario, EXCLUDED.sk_departamento, EXCLUDED.sk_turno,
               EXCLUDED.sk_data_alteracao, EXCLUDED.frequencia_pagamento, EXCLUDED.valor_hora,
               EXCLUDED.valor_hora_anterior, EXCLUDED.variacao_percentual,
               EXCLUDED.salario_anual_estimado, EXCLUDED.eh_reajuste, EXCLUDED.data_modificacao)
    RETURNING (xmax = 0) AS inserido
)
SELECT COUNT(*) FILTER (WHERE inserido)     AS inseridos,
       COUNT(*) FILTER (WHERE NOT inserido) AS alterados
FROM up;
