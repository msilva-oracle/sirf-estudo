@echo off
rem Sobe o financeiro e o mobiliario no Neon. Rode na pasta do projeto: banco\subir_neon.bat
rem A connection string fica so nesta janela (nao e gravada em arquivo).
setlocal
set PSQL=psql
where psql >nul 2>nul || for /d %%D in ("C:\Program Files\PostgreSQL\*") do set PSQL="%%D\bin\psql.exe"
echo Usando %PSQL%
set /p NEON=Cole a connection string do Neon (postgresql://...): 
if "%NEON%"=="" exit /b 1
%PSQL% "%NEON%" -v ON_ERROR_STOP=1 -c "DO $$ BEGIN EXECUTE format('ALTER DATABASE %%I SET timezone = %%L', current_database(), 'America/Sao_Paulo'); END $$;" || exit /b 1
for %%F in (05_financeiro_tabelas.sql dados_locais\06_financeiro_dados.sql 07_financeiro_operacoes.sql 08_mobiliario.sql) do (
  echo.
  echo ==== %%F
  %PSQL% "%NEON%" -v ON_ERROR_STOP=1 -q -f "%~dp0%%F" || (echo ERRO em %%F & exit /b 1)
)
echo.
echo ==== teste com dados ficticios (apaga as parcelas do banco: so na primeira subida)
%PSQL% "%NEON%" -v ON_ERROR_STOP=1 -q -f "%~dp0testes\financeiro_cenario.sql" >nul || exit /b 1
%PSQL% "%NEON%" -c "select id, vlr_total from sirf_financeiro.debitos(900001, timestamp '2026-12-07') order by id"
echo Esperado: 1 = 1492.16 ^| 2 = 647.23 ^| 3 = 300.00 ^| 4 = 1715.22
endlocal
