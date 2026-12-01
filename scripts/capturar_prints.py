"""Captura prints da interface do Airflow para a documentação (docs/evidencias).

Executado em container Playwright, com o ambiente no ar, a partir da raiz do projeto:
  docker run --rm --network host -v ${PWD}/docs/evidencias:/out -v ${PWD}/scripts:/scripts \
      mcr.microsoft.com/playwright/python:v1.65.2-noble \
      bash -c "pip install -q playwright==1.65.2 && python /scripts/capturar_prints.py"
"""
import json
import os
import urllib.request

from playwright.sync_api import sync_playwright

BASE = os.environ.get("AIRFLOW_URL", "http://host.docker.internal:8080")
OUT = "/out"


def ultima_execucao(dag_id: str) -> str:
    with urllib.request.urlopen(
        f"{BASE}/api/v2/dags/{dag_id}/dagRuns?order_by=-run_after&limit=1"
    ) as r:
        return json.load(r)["dag_runs"][0]["dag_run_id"]


def preparar(page, painel_principal: int):
    page.add_init_script(
        "localStorage.setItem('react-resizable-panels:grid-ltr',"
        f" JSON.stringify({{'main-panel': {painel_principal}, 'details-panel': {100 - painel_principal}}}));"
        "localStorage.setItem('chakra-ui-color-mode', 'light');"
        "localStorage.setItem('theme', 'light');"
    )


def grafo(browser, dag_id: str, arquivo: str, painel: int = 78):
    ctx = browser.new_context(viewport={"width": 1700, "height": 900},
                              device_scale_factor=2, color_scheme="light", locale="pt-BR")
    page = ctx.new_page()
    preparar(page, painel)
    run_id = ultima_execucao(dag_id)
    page.goto(f"{BASE}/dags/{dag_id}/runs/{run_id}", wait_until="networkidle")
    page.get_by_role("button", name="Mostrar Gráfico (Pressione g)").click()
    page.wait_for_timeout(1500)
    expandir = page.get_by_role("button", name="Expandir todos os grupos de tarefas")
    if expandir.count():
        expandir.click()
    page.wait_for_timeout(2500)
    fit = page.locator(".react-flow__controls-fitview")
    if fit.count():
        fit.click()
        page.wait_for_timeout(1000)
    page.screenshot(path=f"{OUT}/{arquivo}")
    ctx.close()


def pagina(browser, url: str, arquivo: str, painel: int = 30, altura: int = 900):
    ctx = browser.new_context(viewport={"width": 1700, "height": altura},
                              device_scale_factor=2, color_scheme="light", locale="pt-BR")
    page = ctx.new_page()
    preparar(page, painel)
    page.goto(f"{BASE}{url}", wait_until="networkidle")
    page.wait_for_timeout(2500)
    page.screenshot(path=f"{OUT}/{arquivo}")
    ctx.close()


with sync_playwright() as p:
    browser = p.chromium.launch()
    grafo(browser, "etl_rh_incremental", "dag_etl_rh_incremental_grafo.png")
    grafo(browser, "simular_alteracoes_oltp", "dag_simular_alteracoes_grafo.png")
    pagina(browser, "/dags", "dags_cadastradas.png", altura=600)
    pagina(browser, "/dags/etl_rh_incremental", "dag_etl_rh_incremental_grade.png", painel=35)
    pagina(browser, "/dags/etl_rh_incremental/runs", "dag_etl_rh_incremental_execucoes.png", painel=25)
    browser.close()
print("prints gerados")
