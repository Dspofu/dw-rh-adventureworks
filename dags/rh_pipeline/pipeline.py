"""Funções da ETL incremental de RH, chamadas pelas tarefas das DAGs.

Fluxo:
  1. criar_estruturas   -> executa os DDLs idempotentes (staging, controle e DW)
  2. extrair_fonte      -> lê da origem somente a janela (watermark - sobreposição, agora]
                           e faz upsert na staging, comparando conteúdo
  3. carregar_tabela_dw -> propaga ao DW apenas as linhas da staging alteradas
                           desde a última carga daquela tabela
  4. validar_carga      -> checagens de consistência entre staging e DW
  5. calcular_kpis      -> executa os 10 indicadores e grava os resultados
"""
from __future__ import annotations

import json
import logging
import os
import re
from datetime import timedelta
from pathlib import Path

from rh_pipeline.fontes import FONTES_POR_NOME

log = logging.getLogger(__name__)

CONN_ORIGEM = "mssql_adventureworks"
CONN_DW = "dw_postgres"
SQL_DIR = Path(os.environ.get("SQL_DIR", "/opt/airflow/sql"))

# Releitura de 1 dia antes do último watermark: protege contra registros
# gravados na origem com ModifiedDate próximo ao limite da execução anterior.
SOBREPOSICAO = timedelta(days=1)
TAMANHO_LOTE = 5000

DDL_ARQUIVOS = ["ddl/01_staging_etl.sql", "ddl/02_data_warehouse.sql"]

CARGAS_DW = {
    "dw.d_calendario": "load/01_d_calendario.sql",
    "dw.d_departamento": "load/02_d_departamento.sql",
    "dw.d_turno": "load/03_d_turno.sql",
    "dw.d_funcionario": "load/04_d_funcionario.sql",
    "dw.f_remuneracao": "load/05_f_remuneracao.sql",
}


def _hook_dw():
    from airflow.providers.postgres.hooks.postgres import PostgresHook
    return PostgresHook(postgres_conn_id=CONN_DW)


def _hook_origem():
    from airflow.providers.microsoft.mssql.hooks.mssql import MsSqlHook
    return MsSqlHook(mssql_conn_id=CONN_ORIGEM)


def _ler_sql(relativo: str) -> str:
    return (SQL_DIR / relativo).read_text(encoding="utf-8")


# ---------------------------------------------------------------------------
# 1. Estruturas
# ---------------------------------------------------------------------------
def criar_estruturas() -> None:
    conn = _hook_dw().get_conn()
    try:
        with conn, conn.cursor() as cur:
            for arquivo in DDL_ARQUIVOS:
                log.info("Executando %s", arquivo)
                cur.execute(_ler_sql(arquivo))
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# 2. Extração incremental OLTP -> staging
# ---------------------------------------------------------------------------
def extrair_fonte(nome: str, run_id: str) -> dict:
    fonte = FONTES_POR_NOME[nome]
    chave_wm = f"origem.{fonte.tabela_origem}"
    conn_dw = _hook_dw().get_conn()
    conn_src = _hook_origem().get_conn()
    try:
        with conn_dw:
            with conn_dw.cursor() as cur:
                # Bloqueia a linha de controle desta fonte durante a transação
                cur.execute(
                    "SELECT ultimo_watermark FROM etl.watermark WHERE tabela = %s FOR UPDATE",
                    (chave_wm,),
                )
                linha = cur.fetchone()
                ultimo_wm = linha[0] if linha else None

                # Limite superior da janela = relógio da própria origem
                src_cur = conn_src.cursor()
                src_cur.execute("SELECT CAST(SYSDATETIME() AS datetime2(3))")
                agora_origem = src_cur.fetchone()[0]

                if ultimo_wm is not None and agora_origem < ultimo_wm:
                    raise RuntimeError(
                        f"Relógio da origem ({agora_origem}) anterior ao watermark ({ultimo_wm})."
                    )

                inicio = ultimo_wm - SOBREPOSICAO if ultimo_wm else None
                consulta = f"SELECT * FROM ({fonte.consulta}) AS q WHERE q.ModifiedDate <= %s"
                params: tuple = (agora_origem,)
                if inicio is not None:
                    consulta += " AND q.ModifiedDate > %s"
                    params = (agora_origem, inicio)
                log.info("%s: janela (%s, %s]", fonte.tabela_origem, inicio or "início", agora_origem)
                src_cur.execute(consulta, params)

                colunas = ", ".join(fonte.colunas)
                nao_chave = [c for c in fonte.colunas if c not in fonte.chave]
                cur.execute(
                    f"CREATE TEMP TABLE tmp_{nome} ON COMMIT DROP AS "
                    f"SELECT {colunas} FROM stg.{nome} WITH NO DATA"
                )
                lidas = 0
                while True:
                    lote = src_cur.fetchmany(TAMANHO_LOTE)
                    if not lote:
                        break
                    marcadores = ", ".join(["%s"] * len(fonte.colunas))
                    cur.executemany(
                        f"INSERT INTO tmp_{nome} ({colunas}) VALUES ({marcadores})", lote
                    )
                    lidas += len(lote)

                # Upsert: só atualiza quando o conteúdo realmente mudou
                set_clause = ", ".join(f"{c} = EXCLUDED.{c}" for c in nao_chave)
                antigos = ", ".join(f"t.{c}" for c in nao_chave)
                novos = ", ".join(f"EXCLUDED.{c}" for c in nao_chave)
                cur.execute(
                    f"""
                    WITH up AS (
                        INSERT INTO stg.{nome} AS t ({colunas})
                        SELECT {colunas} FROM tmp_{nome}
                        ON CONFLICT ({", ".join(fonte.chave)}) DO UPDATE
                            SET {set_clause}, _atualizado_em = now()
                            WHERE ({antigos}) IS DISTINCT FROM ({novos})
                        RETURNING (xmax = 0) AS inserido
                    )
                    SELECT COUNT(*) FILTER (WHERE inserido), COUNT(*) FILTER (WHERE NOT inserido)
                    FROM up
                    """
                )
                inseridas, alteradas = cur.fetchone()

                cur.execute(
                    """
                    INSERT INTO etl.watermark (tabela, ultimo_watermark, atualizado_em)
                    VALUES (%s, %s, now())
                    ON CONFLICT (tabela) DO UPDATE
                        SET ultimo_watermark = EXCLUDED.ultimo_watermark, atualizado_em = now()
                    """,
                    (chave_wm, agora_origem),
                )
                cur.execute(
                    """
                    INSERT INTO etl.extraction_log (run_id, tabela_origem, janela_inicio, janela_fim,
                                                    linhas_lidas, linhas_inseridas, linhas_alteradas)
                    VALUES (%s, %s, %s, %s, %s, %s, %s)
                    """,
                    (run_id, fonte.tabela_origem, inicio, agora_origem, lidas, inseridas, alteradas),
                )
    finally:
        conn_src.close()
        conn_dw.close()

    resultado = {"tabela": fonte.tabela_origem, "lidas": lidas,
                 "inseridas": inseridas, "alteradas": alteradas}
    log.info("Extração concluída: %s", resultado)
    return resultado


# ---------------------------------------------------------------------------
# 3. Carga incremental staging -> DW
# ---------------------------------------------------------------------------
def carregar_tabela_dw(tabela: str, run_id: str) -> dict:
    chave_wm = f"dw.carga.{tabela}"
    conn = _hook_dw().get_conn()
    try:
        with conn, conn.cursor() as cur:
            cur.execute(
                "SELECT ultimo_watermark FROM etl.watermark WHERE tabela = %s FOR UPDATE",
                (chave_wm,),
            )
            linha = cur.fetchone()
            desde = linha[0] if linha else "-infinity"
            # Instante desta carga (início da transação); vira o próximo "desde"
            cur.execute("SELECT now()::timestamp")
            agora = cur.fetchone()[0]

            log.info("%s: processando alterações da staging desde %s", tabela, desde)
            cur.execute(_ler_sql(CARGAS_DW[tabela]), {"desde": desde})
            inseridas, alteradas = cur.fetchone()

            cur.execute(
                """
                INSERT INTO etl.watermark (tabela, ultimo_watermark, atualizado_em)
                VALUES (%s, %s, now())
                ON CONFLICT (tabela) DO UPDATE
                    SET ultimo_watermark = EXCLUDED.ultimo_watermark, atualizado_em = now()
                """,
                (chave_wm, agora),
            )
            cur.execute(
                """
                INSERT INTO etl.load_log (run_id, tabela_destino, linhas_inseridas, linhas_alteradas)
                VALUES (%s, %s, %s, %s)
                """,
                (run_id, tabela, inseridas, alteradas),
            )
    finally:
        conn.close()
    resultado = {"tabela": tabela, "inseridas": inseridas, "alteradas": alteradas}
    log.info("Carga concluída: %s", resultado)
    return resultado


# ---------------------------------------------------------------------------
# 4. Validação
# ---------------------------------------------------------------------------
VALIDACOES = {
    "fato_vs_staging": """
        SELECT (SELECT COUNT(*) FROM stg.employee_pay_history) - (SELECT COUNT(*) FROM dw.f_remuneracao)
    """,
    "funcionarios_sem_dimensao": """
        SELECT COUNT(*) FROM stg.employee e
        LEFT JOIN dw.d_funcionario d USING (business_entity_id)
        WHERE d.sk_funcionario IS NULL
    """,
    "fato_sem_departamento": "SELECT COUNT(*) FROM dw.f_remuneracao WHERE sk_departamento = -1",
    "fato_sem_turno": "SELECT COUNT(*) FROM dw.f_remuneracao WHERE sk_turno = -1",
    "granularidade_duplicada": """
        SELECT COUNT(*) FROM (
            SELECT business_entity_id, data_alteracao FROM dw.f_remuneracao
            GROUP BY 1, 2 HAVING COUNT(*) > 1) x
    """,
}


def validar_carga() -> dict:
    conn = _hook_dw().get_conn()
    resultados = {}
    try:
        with conn, conn.cursor() as cur:
            for nome, sql in VALIDACOES.items():
                cur.execute(sql)
                resultados[nome] = int(cur.fetchone()[0])
    finally:
        conn.close()
    log.info("Validações: %s", resultados)
    falhas = {k: v for k, v in resultados.items()
              if v != 0 and k in ("fato_vs_staging", "funcionarios_sem_dimensao",
                                   "granularidade_duplicada")}
    if falhas:
        raise ValueError(f"Validação falhou: {falhas}")
    return resultados


# ---------------------------------------------------------------------------
# 5. Indicadores
# ---------------------------------------------------------------------------
PADRAO_KPI = re.compile(r"^--\s*KPI\s+(\d+)\s*:\s*(.+)$", re.MULTILINE)


def carregar_kpis() -> list[tuple[int, str, str]]:
    texto = _ler_sql("kpis/kpis_rh.sql")
    marcas = list(PADRAO_KPI.finditer(texto))
    kpis = []
    for i, m in enumerate(marcas):
        fim = marcas[i + 1].start() if i + 1 < len(marcas) else len(texto)
        bloco = texto[m.end():fim]
        # remove linhas de comentário e mantém apenas o SELECT/WITH
        sql = "\n".join(l for l in bloco.splitlines() if not l.strip().startswith("--")).strip()
        kpis.append((int(m.group(1)), m.group(2).strip(), sql.rstrip(";")))
    return kpis


def calcular_kpis(run_id: str) -> int:
    conn = _hook_dw().get_conn()
    try:
        with conn, conn.cursor() as cur:
            for numero, titulo, sql in carregar_kpis():
                cur.execute(sql)
                colunas = [getattr(d, "name", None) or d[0] for d in cur.description]
                linhas = [dict(zip(colunas, r)) for r in cur.fetchall()]
                log.info("KPI %s - %s\n%s", numero, titulo,
                         json.dumps(linhas, ensure_ascii=False, default=str, indent=1))
                cur.execute(
                    "INSERT INTO etl.kpi_resultado (run_id, kpi_numero, kpi_titulo, resultado) "
                    "VALUES (%s, %s, %s, %s)",
                    (run_id, numero, titulo, json.dumps(linhas, ensure_ascii=False, default=str)),
                )
    finally:
        conn.close()
    return numero
