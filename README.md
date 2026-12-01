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

- Airflow: <http://localhost:8080> (modo local, sem login).
- A DAG `etl_rh_incremental` roda diariamente (`@daily`) e pode ser disparada manualmente.
- A DAG `simular_alteracoes_oltp` insere/altera dados na origem e dispara a ETL,
  para demonstrar a carga incremental.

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
