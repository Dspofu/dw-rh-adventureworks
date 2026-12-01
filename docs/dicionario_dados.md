# Dicionário de dados — DW de Remuneração de RH

Legenda: **PK** chave primária · **FK** chave estrangeira · **U** único · **NN** não nulo.
Sem NN, o campo admite nulo. `SERIAL` gera inteiros sequenciais (chaves substitutas).

## dw.f_remuneracao (fato)

**Granularidade:** uma linha por alteração de remuneração de um funcionário
(par `BusinessEntityID` + `RateChangeDate` de `HumanResources.EmployeePayHistory`).
A primeira linha de cada funcionário é a remuneração de admissão; as demais são reajustes.

| Campo | Tipo | Regra | Descrição / origem |
|---|---|---|---|
| sk_remuneracao | SERIAL | PK, NN | Chave substituta do evento. |
| sk_funcionario | INT | FK, NN | → `d_funcionario`. |
| sk_departamento | INT | FK, NN | → `d_departamento`; departamento vigente na data da alteração (`EmployeeDepartmentHistory`). `-1` = não informado. |
| sk_turno | INT | FK, NN | → `d_turno`; turno vigente na data da alteração. `-1` = não informado. |
| sk_data_alteracao | INT | FK, NN | → `d_calendario`; `RateChangeDate` no formato AAAAMMDD. |
| business_entity_id | INT | U(1), NN | Código do funcionário na origem (dimensão degenerada). |
| data_alteracao | TIMESTAMP | U(1), NN | `RateChangeDate`. Junto com o anterior garante a granularidade. |
| frequencia_pagamento | SMALLINT | NN | `PayFrequency`: 1 = mensal, 2 = quinzenal. |
| valor_hora | NUMERIC(19,4) | NN | `Rate` — valor pago por hora. |
| valor_hora_anterior | NUMERIC(19,4) | | Valor-hora do evento anterior do mesmo funcionário (`LAG`). Nulo na admissão. |
| variacao_percentual | NUMERIC(9,4) | | `(valor_hora / valor_hora_anterior − 1) × 100`. |
| salario_anual_estimado | NUMERIC(19,2) | NN | `valor_hora × 2.080` (40 h/semana × 52 semanas). |
| eh_reajuste | SMALLINT | NN | 0 = remuneração de admissão; 1 = reajuste. Aditivo (soma = nº de reajustes). |
| data_modificacao | TIMESTAMP | NN | Maior `ModifiedDate` entre o salário e a lotação de origem. |
| data_carga | TIMESTAMPTZ | NN | Inserção/atualização no DW. |

## dw.d_funcionario (SCD tipo 1)

| Campo | Tipo | Regra | Descrição / origem |
|---|---|---|---|
| sk_funcionario | SERIAL | PK, NN | Chave substituta. |
| business_entity_id | INT | U, NN | `Employee.BusinessEntityID`. |
| nome_completo | VARCHAR(160) | NN | `Person.FirstName + MiddleName + LastName`. |
| login | VARCHAR(256) | NN | `Employee.LoginID`. |
| cargo | VARCHAR(50) | NN | `Employee.JobTitle`. |
| nivel_organizacional | SMALLINT | NN | `OrganizationLevel` (0 = CEO; nulo na origem é tratado como 0). |
| genero | VARCHAR(10) | NN | `Gender` traduzido (Masculino/Feminino). |
| estado_civil | VARCHAR(10) | NN | `MaritalStatus` traduzido (Casado/Solteiro). |
| data_nascimento | DATE | NN | `BirthDate`. |
| data_admissao | DATE | NN | `HireDate`. |
| assalariado | BOOLEAN | NN | `SalariedFlag` (verdadeiro = mensalista, falso = horista). |
| ativo | BOOLEAN | NN | `CurrentFlag`. |
| horas_ferias | SMALLINT | NN | `VacationHours` — saldo atual. |
| horas_licenca_medica | SMALLINT | NN | `SickLeaveHours` — saldo atual. |
| data_carga | TIMESTAMPTZ | NN | Inserção/atualização no DW. |

## dw.d_departamento (SCD tipo 1)

| Campo | Tipo | Regra | Descrição / origem |
|---|---|---|---|
| sk_departamento | SERIAL | PK, NN | Chave substituta (`-1` = não informado). |
| department_id | INT | U, NN | `Department.DepartmentID`. |
| nome | VARCHAR(50) | NN | `Department.Name`. |
| grupo | VARCHAR(50) | NN | `Department.GroupName` (grupo funcional). |
| data_carga | TIMESTAMPTZ | NN | Inserção/atualização no DW. |

## dw.d_turno (SCD tipo 1)

| Campo | Tipo | Regra | Descrição / origem |
|---|---|---|---|
| sk_turno | SERIAL | PK, NN | Chave substituta (`-1` = não informado). |
| shift_id | INT | U, NN | `Shift.ShiftID`. |
| nome | VARCHAR(50) | NN | `Shift.Name` (Day, Evening, Night). |
| hora_inicio | TIME | | `Shift.StartTime`. |
| hora_fim | TIME | | `Shift.EndTime`. |
| data_carga | TIMESTAMPTZ | NN | Inserção/atualização no DW. |

## dw.d_calendario

| Campo | Tipo | Regra | Descrição |
|---|---|---|---|
| sk_data | INT | PK, NN | Data no formato AAAAMMDD. |
| data_completa | DATE | U, NN | Data. |
| ano, semestre, trimestre, mes, dia | SMALLINT | NN | Partes da data. |
| nome_mes | VARCHAR(20) | NN | Nome do mês em português. |
| dia_semana | SMALLINT | NN | ISO (1 = segunda … 7 = domingo). |
| nome_dia_semana | VARCHAR(20) | NN | Nome do dia em português. |
| fim_de_semana | BOOLEAN | NN | Sábado ou domingo. |

## Tabelas de controle (schema `etl`)

| Tabela | Finalidade |
|---|---|
| etl.watermark | Último watermark por tabela de origem (`origem.<tabela>`, relógio do SQL Server) e por tabela do DW (`dw.carga.<tabela>`, instante da última carga). |
| etl.extraction_log | Janela usada em cada extração, linhas lidas, inseridas e alteradas na staging. |
| etl.load_log | Linhas inseridas e alteradas em cada dimensão/fato por execução. |
| etl.kpi_resultado | Resultado (JSON) de cada KPI por execução do DAG. |
