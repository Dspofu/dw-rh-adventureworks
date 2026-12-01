"""Definição das tabelas de origem (OLTP AdventureWorks) extraídas para a staging.

Cada fonte define a consulta no SQL Server, as colunas na staging e a chave natural.
Todas as consultas expõem a coluna ModifiedDate, usada como marca d'água incremental.
Tipos de data/hora são convertidos para texto ISO na origem para evitar diferenças
de driver; o PostgreSQL converte de volta ao gravar na staging.
"""
from dataclasses import dataclass


@dataclass(frozen=True)
class Fonte:
    nome: str            # identificador da tarefa e da staging (stg.<nome>)
    tabela_origem: str   # nome da tabela no OLTP (documentação e log)
    consulta: str        # SELECT na origem; deve expor ModifiedDate
    colunas: tuple       # colunas na mesma ordem do SELECT
    chave: tuple         # chave natural na staging


FONTES = [
    Fonte(
        nome="department",
        tabela_origem="HumanResources.Department",
        consulta="""
            SELECT DepartmentID, Name, GroupName, ModifiedDate
            FROM HumanResources.Department
        """,
        colunas=("department_id", "name", "group_name", "modified_date"),
        chave=("department_id",),
    ),
    Fonte(
        nome="shift",
        tabela_origem="HumanResources.Shift",
        consulta="""
            SELECT ShiftID, Name,
                   CONVERT(varchar(8), StartTime, 108) AS StartTime,
                   CONVERT(varchar(8), EndTime, 108)   AS EndTime,
                   ModifiedDate
            FROM HumanResources.Shift
        """,
        colunas=("shift_id", "name", "start_time", "end_time", "modified_date"),
        chave=("shift_id",),
    ),
    Fonte(
        nome="employee",
        tabela_origem="HumanResources.Employee",
        consulta="""
            SELECT BusinessEntityID, LoginID, JobTitle, OrganizationLevel,
                   CONVERT(varchar(10), BirthDate, 23) AS BirthDate,
                   MaritalStatus, Gender,
                   CONVERT(varchar(10), HireDate, 23)  AS HireDate,
                   SalariedFlag, VacationHours, SickLeaveHours, CurrentFlag,
                   ModifiedDate
            FROM HumanResources.Employee
        """,
        colunas=("business_entity_id", "login_id", "job_title", "organization_level",
                 "birth_date", "marital_status", "gender", "hire_date", "salaried_flag",
                 "vacation_hours", "sick_leave_hours", "current_flag", "modified_date"),
        chave=("business_entity_id",),
    ),
    Fonte(
        nome="person",
        tabela_origem="Person.Person",
        consulta="""
            SELECT p.BusinessEntityID, p.FirstName, p.MiddleName, p.LastName, p.ModifiedDate
            FROM Person.Person p
            WHERE p.BusinessEntityID IN (SELECT BusinessEntityID FROM HumanResources.Employee)
        """,
        colunas=("business_entity_id", "first_name", "middle_name", "last_name", "modified_date"),
        chave=("business_entity_id",),
    ),
    Fonte(
        nome="employee_department_history",
        tabela_origem="HumanResources.EmployeeDepartmentHistory",
        consulta="""
            SELECT BusinessEntityID, DepartmentID, ShiftID,
                   CONVERT(varchar(10), StartDate, 23) AS StartDate,
                   CONVERT(varchar(10), EndDate, 23)   AS EndDate,
                   ModifiedDate
            FROM HumanResources.EmployeeDepartmentHistory
        """,
        colunas=("business_entity_id", "department_id", "shift_id", "start_date",
                 "end_date", "modified_date"),
        chave=("business_entity_id", "start_date", "department_id", "shift_id"),
    ),
    Fonte(
        nome="employee_pay_history",
        tabela_origem="HumanResources.EmployeePayHistory",
        consulta="""
            SELECT BusinessEntityID, RateChangeDate,
                   CAST(Rate AS decimal(19,4)) AS Rate,
                   PayFrequency, ModifiedDate
            FROM HumanResources.EmployeePayHistory
        """,
        colunas=("business_entity_id", "rate_change_date", "rate", "pay_frequency",
                 "modified_date"),
        chave=("business_entity_id", "rate_change_date"),
    ),
]

FONTES_POR_NOME = {f.nome: f for f in FONTES}
