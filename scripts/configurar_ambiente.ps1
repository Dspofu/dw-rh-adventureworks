# Gera o arquivo .env com senhas e segredos aleatórios (executar uma vez na raiz do projeto).
$raiz = Split-Path -Parent $PSScriptRoot
$destino = Join-Path $raiz ".env"
if (Test-Path $destino) { Write-Host ".env já existe; nada a fazer."; exit 0 }
function Novo-Segredo([int]$n) { -join ((48..57) + (65..90) + (97..122) | Get-Random -Count $n | ForEach-Object { [char]$_ }) }
$bytes = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$fernet = [Convert]::ToBase64String($bytes).Replace('+','-').Replace('/','_')
@"
MSSQL_SA_PASSWORD=Rh_$(Novo-Segredo 16)_9a
DW_USER=dw_admin
DW_PASSWORD=$(Novo-Segredo 20)
DW_DB=dw_rh
AIRFLOW_DB_PASSWORD=$(Novo-Segredo 20)
AIRFLOW_JWT_SECRET=$(Novo-Segredo 40)
AIRFLOW_FERNET_KEY=$fernet
"@ | Out-File -Encoding ascii $destino
Write-Host ".env criado em $destino"
