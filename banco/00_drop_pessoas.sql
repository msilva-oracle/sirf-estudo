-- =============================================================================
-- 00_drop_pessoas.sql  -  Remove a tabela "pessoas" criada na primeira versão
-- e tudo o que dependia dela. Pode rodar mais de uma vez.
-- =============================================================================

DROP TABLE IF EXISTS sirf.pessoas_historico CASCADE;
DROP TABLE IF EXISTS sirf.pessoas CASCADE;

DROP FUNCTION IF EXISTS sirf.popular_pessoas(int, float8);
DROP FUNCTION IF EXISTS sirf.trg_pessoas_alteracao();
DROP FUNCTION IF EXISTS sirf.trg_pessoas_carimbo();
DROP FUNCTION IF EXISTS sirf.trg_pessoas_historico();
DROP FUNCTION IF EXISTS sirf.gerar_cpf();
DROP FUNCTION IF EXISTS sirf.gerar_cnpj(boolean);
DROP FUNCTION IF EXISTS sirf.gerar_telefone(boolean);
DROP FUNCTION IF EXISTS sirf.sorteia(text[]);
DROP FUNCTION IF EXISTS sirf.usuario_atual();

-- As funções de CPF/CNPJ (cpf_valido, cnpj_valido...) são recriadas pelo 01_rf_pessoas.sql
