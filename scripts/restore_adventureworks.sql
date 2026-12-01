-- Restaura o AdventureWorks somente se o banco ainda não existir (execução idempotente).
IF DB_ID('AdventureWorks') IS NULL
BEGIN
    PRINT 'Restaurando AdventureWorks a partir de /backup/AdventureWorks2025.bak...';
    RESTORE DATABASE AdventureWorks
        FROM DISK = '/backup/AdventureWorks2025.bak'
        WITH REPLACE,
             MOVE 'AdventureWorks'     TO '/var/opt/mssql/data/AdventureWorks.mdf',
             MOVE 'AdventureWorks_log' TO '/var/opt/mssql/data/AdventureWorks_log.ldf';
END
ELSE
    PRINT 'AdventureWorks já restaurado.';
GO
