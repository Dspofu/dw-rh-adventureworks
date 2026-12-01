"""DAG de teste: simula movimentações de RH na origem (SQL Server) e dispara a ETL.

Serve para comprovar a carga incremental: após a carga inicial, esta DAG
  1. cria um novo departamento;
  2. admite um novo funcionário (Person + Employee + lotação + salário);
  3. transfere um funcionário existente para o novo departamento;
  4. concede reajuste de 8% a cinco funcionários;
  5. atualiza o saldo de férias de dez funcionários;
e então dispara etl_rh_incremental, que deve processar somente essas linhas.
Execução manual (sem agendamento).
"""
from datetime import datetime

from airflow.sdk import dag, task
from airflow.providers.standard.operators.trigger_dagrun import TriggerDagRunOperator

CONN_ORIGEM = "mssql_adventureworks"


def _executar_tsql(sql: str) -> list:
    from airflow.providers.microsoft.mssql.hooks.mssql import MsSqlHook
    conn = MsSqlHook(mssql_conn_id=CONN_ORIGEM).get_conn()
    try:
        cur = conn.cursor()
        cur.execute(sql)
        linhas = cur.fetchall() if cur.description else []
        conn.commit()
        return [list(map(str, l)) for l in linhas]
    finally:
        conn.close()


@dag(
    dag_id="simular_alteracoes_oltp",
    description="Simula inserções e alterações no OLTP para testar a ETL incremental",
    schedule=None,
    start_date=datetime(2026, 11, 1),
    catchup=False,
    max_active_runs=1,
    tags=["teste", "rh", "incremental"],
    doc_md=__doc__,
)
def simular_alteracoes_oltp():

    @task
    def criar_departamento():
        return _executar_tsql("""
            SET NOCOUNT ON;
            IF NOT EXISTS (SELECT 1 FROM HumanResources.Department WHERE Name = N'Data Analytics')
                INSERT INTO HumanResources.Department (Name, GroupName, ModifiedDate)
                VALUES (N'Data Analytics', N'Research and Development', GETDATE());
            SELECT DepartmentID, Name FROM HumanResources.Department WHERE Name = N'Data Analytics';
        """)

    @task
    def admitir_funcionario():
        # Login único por execução para permitir rodar a simulação mais de uma vez
        sufixo = datetime.now().strftime("%Y%m%d%H%M%S")
        return _executar_tsql(f"""
            SET NOCOUNT ON; SET XACT_ABORT ON;
            BEGIN TRAN;
            DECLARE @id INT, @dep SMALLINT;
            -- posição hierárquica: subordinada ao gerente de P&D (BusinessEntityID 10)
            DECLARE @gerente hierarchyid = (SELECT OrganizationNode FROM HumanResources.Employee
                                            WHERE BusinessEntityID = 10);
            DECLARE @ultimo hierarchyid = (SELECT MAX(OrganizationNode) FROM HumanResources.Employee
                                           WHERE OrganizationNode.GetAncestor(1) = @gerente);
            INSERT INTO Person.BusinessEntity (ModifiedDate) VALUES (GETDATE());
            SET @id = SCOPE_IDENTITY();
            INSERT INTO Person.Person (BusinessEntityID, PersonType, FirstName, LastName, ModifiedDate)
            VALUES (@id, 'EM', N'Ana', N'Analista {sufixo}', GETDATE());
            INSERT INTO HumanResources.Employee (BusinessEntityID, NationalIDNumber, LoginID,
                OrganizationNode, JobTitle, BirthDate, MaritalStatus, Gender, HireDate, SalariedFlag,
                VacationHours, SickLeaveHours, CurrentFlag, ModifiedDate)
            VALUES (@id, '{sufixo[-9:]}', N'adventure-works\\ana.{sufixo}',
                @gerente.GetDescendant(@ultimo, NULL),
                N'Data Analyst', '1995-03-10', 'S', 'F', CAST(GETDATE() AS date), 1,
                0, 0, 1, GETDATE());
            SELECT @dep = DepartmentID FROM HumanResources.Department WHERE Name = N'Data Analytics';
            INSERT INTO HumanResources.EmployeeDepartmentHistory
                (BusinessEntityID, DepartmentID, ShiftID, StartDate, ModifiedDate)
            VALUES (@id, @dep, 1, CAST(GETDATE() AS date), GETDATE());
            INSERT INTO HumanResources.EmployeePayHistory
                (BusinessEntityID, RateChangeDate, Rate, PayFrequency, ModifiedDate)
            VALUES (@id, GETDATE(), 38.50, 2, GETDATE());
            COMMIT;
            SELECT @id AS NovoBusinessEntityID;
        """)

    @task
    def transferir_funcionario():
        # Transfere o funcionário 250 (lotação atual encerrada hoje, nova lotação aberta)
        return _executar_tsql("""
            SET NOCOUNT ON; SET XACT_ABORT ON;
            DECLARE @dep SMALLINT, @hoje DATE = CAST(GETDATE() AS date), @turno TINYINT;
            SELECT @dep = DepartmentID FROM HumanResources.Department WHERE Name = N'Data Analytics';
            IF NOT EXISTS (SELECT 1 FROM HumanResources.EmployeeDepartmentHistory
                           WHERE BusinessEntityID = 250 AND DepartmentID = @dep)
            BEGIN
                BEGIN TRAN;
                SELECT @turno = ShiftID FROM HumanResources.EmployeeDepartmentHistory
                WHERE BusinessEntityID = 250 AND EndDate IS NULL;
                UPDATE HumanResources.EmployeeDepartmentHistory
                   SET EndDate = @hoje, ModifiedDate = GETDATE()
                 WHERE BusinessEntityID = 250 AND EndDate IS NULL;
                INSERT INTO HumanResources.EmployeeDepartmentHistory
                    (BusinessEntityID, DepartmentID, ShiftID, StartDate, ModifiedDate)
                VALUES (250, @dep, ISNULL(@turno, 1), @hoje, GETDATE());
                COMMIT;
            END
            SELECT BusinessEntityID, DepartmentID, StartDate, EndDate
            FROM HumanResources.EmployeeDepartmentHistory WHERE BusinessEntityID = 250;
        """)

    @task
    def conceder_reajustes():
        # Reajuste de 8% (limitado a 200,00/h pela regra da origem) para 5 funcionários
        return _executar_tsql("""
            SET NOCOUNT ON;
            INSERT INTO HumanResources.EmployeePayHistory
                (BusinessEntityID, RateChangeDate, Rate, PayFrequency, ModifiedDate)
            SELECT a.BusinessEntityID, GETDATE(),
                   CASE WHEN a.Rate * 1.08 > 200 THEN 200 ELSE ROUND(a.Rate * 1.08, 2) END,
                   a.PayFrequency, GETDATE()
            FROM (
                SELECT ph.BusinessEntityID, ph.Rate, ph.PayFrequency,
                       ROW_NUMBER() OVER (PARTITION BY ph.BusinessEntityID
                                          ORDER BY ph.RateChangeDate DESC) AS rn
                FROM HumanResources.EmployeePayHistory ph
                WHERE ph.BusinessEntityID IN (10, 40, 80, 120, 160)
            ) a
            WHERE a.rn = 1;
            SELECT @@ROWCOUNT AS reajustes;
        """)

    @task
    def atualizar_ferias():
        return _executar_tsql("""
            SET NOCOUNT ON;
            UPDATE HumanResources.Employee
               SET VacationHours = CASE WHEN VacationHours >= 90 THEN VacationHours - 10
                                        ELSE VacationHours + 8 END,
                   ModifiedDate = GETDATE()
             WHERE BusinessEntityID BETWEEN 200 AND 209;
            SELECT @@ROWCOUNT AS funcionarios_atualizados;
        """)

    disparar_etl = TriggerDagRunOperator(
        task_id="disparar_etl_incremental",
        trigger_dag_id="etl_rh_incremental",
        wait_for_completion=False,
    )

    alteracoes = [admitir_funcionario(), transferir_funcionario(),
                  conceder_reajustes(), atualizar_ferias()]
    criar_departamento() >> alteracoes
    alteracoes >> disparar_etl


simular_alteracoes_oltp()
