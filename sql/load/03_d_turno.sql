-- SCD tipo 1 para turnos de trabalho.
WITH up AS (
    INSERT INTO dw.d_turno AS d (shift_id, nome, hora_inicio, hora_fim)
    SELECT s.shift_id, s.name, s.start_time, s.end_time
    FROM stg.shift s
    WHERE s._atualizado_em > %(desde)s
    ON CONFLICT (shift_id) DO UPDATE
        SET nome = EXCLUDED.nome,
            hora_inicio = EXCLUDED.hora_inicio,
            hora_fim = EXCLUDED.hora_fim,
            data_carga = now()
        WHERE (d.nome, d.hora_inicio, d.hora_fim)
              IS DISTINCT FROM (EXCLUDED.nome, EXCLUDED.hora_inicio, EXCLUDED.hora_fim)
    RETURNING (xmax = 0) AS inserido
)
SELECT COUNT(*) FILTER (WHERE inserido)     AS inseridos,
       COUNT(*) FILTER (WHERE NOT inserido) AS alterados
FROM up;
