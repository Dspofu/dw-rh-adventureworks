"""DAG principal: ETL incremental AdventureWorks (RH) -> Data Warehouse PostgreSQL.

criar_estruturas
   -> extrair (6 tabelas OLTP em paralelo, por watermark de ModifiedDate)
   -> carregar_dimensoes (calendário, departamento, turno, funcionário em paralelo)
   -> carregar_f_remuneracao
   -> validar_carga
   -> calcular_kpis
"""
from datetime import datetime, timedelta

from airflow.sdk import dag, task, TaskGroup, get_current_context

from rh_pipeline import pipeline
from rh_pipeline.fontes import FONTES


def _run_id() -> str:
    return get_current_context()["run_id"]


@dag(
    dag_id="etl_rh_incremental",
    description="ETL incremental de RH do AdventureWorks para o DW em Star Schema",
    schedule="@daily",
    start_date=datetime(2026, 11, 1),
    catchup=False,
    max_active_runs=1,
    max_active_tasks=4,
    default_args={"retries": 1, "retry_delay": timedelta(minutes=1)},
    tags=["dw", "rh", "incremental"],
    doc_md=__doc__,
)
def etl_rh_incremental():

    @task
    def criar_estruturas():
        pipeline.criar_estruturas()

    with TaskGroup("extrair", tooltip="OLTP -> staging (incremental)") as extrair:
        for fonte in FONTES:
            @task(task_id=f"extrair_{fonte.nome}")
            def _extrair(nome: str = fonte.nome):
                return pipeline.extrair_fonte(nome, _run_id())
            _extrair()

    with TaskGroup("carregar_dimensoes", tooltip="staging -> dimensões (SCD1)") as dimensoes:
        for tabela in ["dw.d_calendario", "dw.d_departamento", "dw.d_turno", "dw.d_funcionario"]:
            @task(task_id=f"carregar_{tabela.split('.')[1]}")
            def _carregar(t: str = tabela):
                return pipeline.carregar_tabela_dw(t, _run_id())
            _carregar()

    @task
    def carregar_f_remuneracao():
        return pipeline.carregar_tabela_dw("dw.f_remuneracao", _run_id())

    @task
    def validar_carga():
        return pipeline.validar_carga()

    @task
    def calcular_kpis():
        return pipeline.calcular_kpis(_run_id())

    criar_estruturas() >> extrair >> dimensoes >> carregar_f_remuneracao() >> validar_carga() >> calcular_kpis()


etl_rh_incremental()
