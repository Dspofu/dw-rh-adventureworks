-- SCD tipo 1: insere departamentos novos e sobrescreve os alterados.
-- Processa apenas linhas da staging alteradas desde a última carga (%(desde)s).
WITH up AS (
    INSERT INTO dw.d_departamento AS d (department_id, nome, grupo)
    SELECT s.department_id, s.name, s.group_name
    FROM stg.department s
    WHERE s._atualizado_em > %(desde)s
    ON CONFLICT (department_id) DO UPDATE
        SET nome = EXCLUDED.nome,
            grupo = EXCLUDED.grupo,
            data_carga = now()
        WHERE (d.nome, d.grupo) IS DISTINCT FROM (EXCLUDED.nome, EXCLUDED.grupo)
    RETURNING (xmax = 0) AS inserido
)
SELECT COUNT(*) FILTER (WHERE inserido)     AS inseridos,
       COUNT(*) FILTER (WHERE NOT inserido) AS alterados
FROM up;
