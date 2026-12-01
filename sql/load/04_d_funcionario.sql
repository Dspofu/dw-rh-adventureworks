-- SCD tipo 1 para funcionários. Combina Employee e Person (nome) e traduz códigos.
-- Um funcionário é reprocessado se mudou em qualquer uma das duas tabelas.
WITH origem AS (
    SELECT e.business_entity_id,
           CONCAT_WS(' ', p.first_name, p.middle_name, p.last_name)           AS nome_completo,
           e.login_id                                                         AS login,
           e.job_title                                                        AS cargo,
           COALESCE(e.organization_level, 0)                                  AS nivel_organizacional,
           CASE e.gender WHEN 'M' THEN 'Masculino' WHEN 'F' THEN 'Feminino' ELSE 'Outro' END AS genero,
           CASE e.marital_status WHEN 'M' THEN 'Casado' WHEN 'S' THEN 'Solteiro' ELSE 'Outro' END AS estado_civil,
           e.birth_date      AS data_nascimento,
           e.hire_date       AS data_admissao,
           e.salaried_flag   AS assalariado,
           e.current_flag    AS ativo,
           e.vacation_hours  AS horas_ferias,
           e.sick_leave_hours AS horas_licenca_medica
    FROM stg.employee e
    LEFT JOIN stg.person p ON p.business_entity_id = e.business_entity_id
    WHERE e._atualizado_em > %(desde)s
       OR p._atualizado_em > %(desde)s
),
up AS (
    INSERT INTO dw.d_funcionario AS d (business_entity_id, nome_completo, login, cargo,
        nivel_organizacional, genero, estado_civil, data_nascimento, data_admissao,
        assalariado, ativo, horas_ferias, horas_licenca_medica)
    SELECT * FROM origem
    ON CONFLICT (business_entity_id) DO UPDATE
        SET nome_completo = EXCLUDED.nome_completo,
            login = EXCLUDED.login,
            cargo = EXCLUDED.cargo,
            nivel_organizacional = EXCLUDED.nivel_organizacional,
            genero = EXCLUDED.genero,
            estado_civil = EXCLUDED.estado_civil,
            data_nascimento = EXCLUDED.data_nascimento,
            data_admissao = EXCLUDED.data_admissao,
            assalariado = EXCLUDED.assalariado,
            ativo = EXCLUDED.ativo,
            horas_ferias = EXCLUDED.horas_ferias,
            horas_licenca_medica = EXCLUDED.horas_licenca_medica,
            data_carga = now()
        WHERE (d.nome_completo, d.login, d.cargo, d.nivel_organizacional, d.genero,
               d.estado_civil, d.data_nascimento, d.data_admissao, d.assalariado,
               d.ativo, d.horas_ferias, d.horas_licenca_medica)
              IS DISTINCT FROM
              (EXCLUDED.nome_completo, EXCLUDED.login, EXCLUDED.cargo, EXCLUDED.nivel_organizacional,
               EXCLUDED.genero, EXCLUDED.estado_civil, EXCLUDED.data_nascimento, EXCLUDED.data_admissao,
               EXCLUDED.assalariado, EXCLUDED.ativo, EXCLUDED.horas_ferias, EXCLUDED.horas_licenca_medica)
    RETURNING (xmax = 0) AS inserido
)
SELECT COUNT(*) FILTER (WHERE inserido)     AS inseridos,
       COUNT(*) FILTER (WHERE NOT inserido) AS alterados
FROM up;
