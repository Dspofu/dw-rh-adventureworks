# Data Warehouse de Remuneração de RH — AdventureWorks + Apache Airflow

Data Warehouse em **Star Schema** sobre o domínio de Recursos Humanos do
AdventureWorks, com **ETL incremental** orquestrada pelo **Apache Airflow 3** e
**10 indicadores** calculados em SQL no **PostgreSQL 16**.

| Camada | Tecnologia | Container |
|---|---|---|
| Origem OLTP | SQL Server 2025 + `AdventureWorks2025.bak` | `rh_oltp_mssql` |
| Staging, controle e DW | PostgreSQL 16 (banco `dw_rh`, schemas `stg`, `etl`, `dw`) | `rh_dw_postgres` |
| Orquestração | Apache Airflow 3.4 (LocalExecutor) | `rh_airflow_*` |

## Como executar

Pré-requisitos: Docker Desktop (≥ 8 GB de RAM livres) e PowerShell.

```powershell
git clone https://github.com/Dspofu/dw-rh-adventureworks.git
cd dw-rh-adventureworks
powershell -ExecutionPolicy Bypass -File .\scripts\configurar_ambiente.ps1   # gera o .env (uma vez)
docker compose up -d --build           # sobe origem, DW e Airflow; restaura o AdventureWorks
```

Sem PowerShell (Linux/macOS): `cp .env.example .env` e troque as senhas antes de subir.
O backup `backup/AdventureWorks2025.bak` é o banco de exemplo oficial da Microsoft
([sql-server-samples](https://github.com/microsoft/sql-server-samples/releases/tag/adventureworks), licença MIT).

### Passo a passo

1. **Subir o ambiente** (comandos acima). A primeira subida baixa as imagens e restaura o
   AdventureWorks; leva alguns minutos. Para acompanhar:
   ```powershell
   docker compose ps
   ```
   Pronto quando `rh_oltp_mssql`, `rh_dw_postgres` e `rh_airflow_apiserver` estiverem `healthy`
   e `rh_oltp_restore` e `rh_airflow_init` tiverem saído com código 0.
2. **Abrir o Airflow** em <http://localhost:8080> (modo local, sem login). Devem aparecer as DAGs
   `etl_rh_incremental` e `simular_alteracoes_oltp`, ambas ativas.
3. **Rodar a carga inicial**: na DAG `etl_rh_incremental`, clique em ▶ (*Trigger*). Ela também roda
   sozinha uma vez por dia (`@daily`). Pela linha de comando:
   ```powershell
   docker exec rh_airflow_scheduler airflow dags trigger etl_rh_incremental
   ```
4. **Testar o incremental**: dispare `simular_alteracoes_oltp`. Ela altera a origem e dispara a ETL,
   que deve processar só as linhas alteradas.
5. **Conferir o resultado no DW**:
   ```powershell
   docker exec -it rh_dw_postgres psql -U dw_admin -d dw_rh
   ```
   ```sql
   SELECT run_id, tabela_origem, linhas_lidas, linhas_inseridas, linhas_alteradas
   FROM etl.extraction_log ORDER BY id DESC LIMIT 12;   -- extrações incrementais
   SELECT COUNT(*) FROM dw.f_remuneracao;                 -- 316 após a carga inicial
   SELECT kpi_numero, kpi_titulo, resultado
   FROM etl.kpi_resultado ORDER BY id DESC LIMIT 10;     -- últimos KPIs
   ```
6. **Desligar**: `docker compose down` (mantém os dados). Para recomeçar do zero, apagando
   os bancos: `docker compose down -v`.

Opcional: os prints de `docs/evidencias/` são gerados por `scripts/capturar_prints.py`
(Playwright em container; o comando está no cabeçalho do script).

## Estrutura

```
airflow/                     imagem do Airflow + provedores (mssql, postgres)
backup/                      AdventureWorks2025.bak (restaurado na 1ª subida)
dags/
  etl_rh_incremental.py      DAG principal (extração -> dimensões -> fato -> validação -> KPIs)
  simular_alteracoes_oltp.py DAG de teste da carga incremental
  rh_pipeline/fontes.py      tabelas de origem, colunas e chaves naturais
  rh_pipeline/pipeline.py    extração por watermark, upserts, validação e KPIs
sql/
  ddl/01_staging_etl.sql     staging (stg) e controle (etl)
  ddl/02_data_warehouse.sql  modelo estrela (dw)
  load/0*_*.sql              cargas incrementais das dimensões e da fato
  kpis/kpis_rh.sql           os 10 indicadores
artigo/                      artigo acadêmico (.docx/.pdf) e figuras
docs/
  diagramas/modelo_estrela.* diagrama (PlantUML + PNG)
  dicionario_dados.md        dicionário de dados
  evidencias/                prints das DAGs e resultados
scripts/                     .env, restore do backup e captura de prints (Playwright)
```

## Modelo dimensional

![Modelo estrela](docs/diagramas/modelo_estrela.png)

- **Fato `dw.f_remuneracao`**: uma linha por alteração de remuneração de um
  funcionário (`EmployeePayHistory`: `BusinessEntityID` + `RateChangeDate`).
- **Dimensões**: `d_funcionario`, `d_departamento`, `d_turno` (SCD tipo 1) e `d_calendario`.
- Detalhes em [docs/dicionario_dados.md](docs/dicionario_dados.md).

## Estratégia incremental

1. **Extração (OLTP → staging)**: para cada tabela, lê somente
   `ModifiedDate ∈ (watermark − 1 dia, agora_da_origem]`. A sobreposição de 1 dia relê
   registros próximos ao limite anterior; o upsert com `IS DISTINCT FROM` descarta o que
   não mudou. Staging, watermark e log são gravados na mesma transação.
2. **Carga (staging → DW)**: cada dimensão/fato guarda seu próprio watermark e processa
   apenas as linhas da staging com `_atualizado_em` posterior à última carga. A fato
   reprocessa somente os funcionários afetados (novo salário ou nova lotação), recalculando
   valor anterior e variação.
3. **Auditoria**: `etl.extraction_log`, `etl.load_log` e `etl.kpi_resultado`.

## Pipeline no Airflow

DAG principal `etl_rh_incremental`: 14 tarefas, `@daily`, `catchup=False`.

```
criar_estruturas -> extrair (6 tabelas em paralelo) -> carregar_dimensoes (4 em paralelo)
                 -> carregar_f_remuneracao -> validar_carga -> calcular_kpis
```

![Grafo da DAG etl_rh_incremental](docs/evidencias/dag_etl_rh_incremental_grafo.png)

DAG `simular_alteracoes_oltp`: altera a origem e dispara a ETL, para demonstrar a carga incremental.

![Grafo da DAG simular_alteracoes_oltp](docs/evidencias/dag_simular_alteracoes_grafo.png)

<details>
<summary>Mais prints: DAGs cadastradas, grade e histórico de execuções</summary>

![DAGs cadastradas no Airflow](docs/evidencias/dags_cadastradas.png)

![Grade de execuções da DAG etl_rh_incremental](docs/evidencias/dag_etl_rh_incremental_grade.png)

![Histórico de execuções da DAG etl_rh_incremental](docs/evidencias/dag_etl_rh_incremental_execucoes.png)

</details>

## Comprovação da carga incremental

Linhas por tabela de origem na staging (lidas/inseridas/alteradas), extraídas de `etl.extraction_log`:

| Execução | Department | Shift | Employee | Person | DeptHistory | PayHistory |
|---|---|---|---|---|---|---|
| 1. Carga inicial | 16/16/0 | 3/3/0 | 290/290/0 | 290/290/0 | 296/296/0 | 316/316/0 |
| 2. Sem alterações na origem | 0/0/0 | 0/0/0 | 0/0/0 | 0/0/0 | 0/0/0 | 0/0/0 |
| 3. Após a simulação | 1/1/0 | 0/0/0 | 11/1/10 | 1/1/0 | 3/2/1 | 6/6/0 |
| 4. Reexecução imediata | 1/0/0 | 0/0/0 | 11/0/0 | 1/0/0 | 3/0/0 | 6/0/0 |
| 5. Ajuste de hierarquia | 1/0/0 | 0/0/0 | 11/0/1 | 1/0/0 | 3/0/0 | 6/0/0 |

Sem mudanças na origem, nenhuma linha é lida; após a simulação, só as linhas alteradas são
processadas, e a fato recebe 6 linhas novas sem tocar as outras 316. Logs completos e resultados
dos KPIs em [docs/evidencias/](docs/evidencias/).

## Indicadores

| # | Indicador |
|---|---|
| 1 | Quadro de funcionários ativos (assalariados × horistas) |
| 2 | Custo anual estimado da folha |
| 3 | Valor-hora médio vigente por departamento |
| 4 | Equidade salarial por gênero e nível organizacional |
| 5 | Distribuição do quadro por turno |
| 6 | Evolução anual de admissões e reajustes |
| 7 | Taxa de funcionários reajustados por departamento |
| 8 | Tempo médio de casa por grupo de departamento |
| 9 | Saldo médio de férias e licença médica por nível organizacional |
| 10 | Concentração da folha por decil salarial (Pareto) |
