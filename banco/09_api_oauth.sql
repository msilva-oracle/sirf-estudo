-- =============================================================================
-- 09_api_oauth.sql  -  API de integração com OAuth2 (client credentials), no modelo do ORDS
-- Pode rodar mais de uma vez.
--
-- Como funciona (igual ao ORDS):
--   1. Cada sistema cliente recebe um client_id e um client_secret.
--   2. Ele chama POST /oauth/token com essas credenciais e recebe um token opaco
--      (texto aleatório) que vale 1 hora.
--   3. Chama a API com "Authorization: Bearer <token>".
--   4. Venceu? Pede outro token em /oauth/token.
--
-- Segurança: o banco guarda só o HASH do secret (PBKDF2) e o HASH do token (SHA-256).
-- Quem copiar estas tabelas não consegue usar nenhuma credencial.
--
-- Clientes são cadastrados pela linha de comando (dentro da pasta backend):
--   python -m app.api_clientes criar NFE "Sistema NFS-e" indicadores:ler,assistente:perguntar
-- =============================================================================

SET search_path TO sirf, public;

-- Sistemas que podem usar a API (equivalente ao OAUTH.CREATE_CLIENT do ORDS)
CREATE TABLE IF NOT EXISTS sirf.api_clientes (
  id                     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  clie_sigla             varchar(30)   NOT NULL,   -- nome curto usado nos comandos (NFE, DIPAM...)
  clie_nome              varchar(150)  NOT NULL,
  clie_client_id         varchar(64)   NOT NULL,   -- público, gerado pelo sistema
  clie_secret_hash       varchar(200)  NOT NULL,   -- nunca o secret; só o hash PBKDF2
  clie_escopos           text[]        NOT NULL DEFAULT '{}',
  clie_sta_ativo         char(1)       NOT NULL DEFAULT 'S',
  clie_dat_inclusao      timestamptz   NOT NULL DEFAULT now(),
  clie_dat_ultimo_token  timestamptz,
  CONSTRAINT ck_api_clientes_ativo CHECK (clie_sta_ativo IN ('S', 'N')),
  CONSTRAINT ck_api_clientes_sigla CHECK (clie_sigla = upper(clie_sigla))
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_api_clientes_sigla     ON sirf.api_clientes (clie_sigla);
CREATE UNIQUE INDEX IF NOT EXISTS ux_api_clientes_client_id ON sirf.api_clientes (clie_client_id);

-- Tokens emitidos. Cada pedido em /oauth/token gera um novo; os anteriores valem até vencer.
CREATE TABLE IF NOT EXISTS sirf.api_tokens (
  toke_hash           char(64)     PRIMARY KEY,   -- SHA-256 do token entregue ao cliente
  clie_id             bigint       NOT NULL REFERENCES sirf.api_clientes (id) ON DELETE CASCADE,
  toke_escopos        text[]       NOT NULL,
  toke_dat_criacao    timestamptz  NOT NULL DEFAULT now(),
  toke_dat_expiracao  timestamptz  NOT NULL
);

CREATE INDEX IF NOT EXISTS ix_api_tokens_expiracao ON sirf.api_tokens (toke_dat_expiracao);
CREATE INDEX IF NOT EXISTS ix_api_tokens_cliente   ON sirf.api_tokens (clie_id);

-- -----------------------------------------------------------------------------
-- Regra de negócio no banco: indicadores do cadastro de Pessoas.
-- Usada pela API (GET /api/v1/indicadores/pessoas) e pelo assistente de IA,
-- para os dois sempre darem o mesmo número.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_indicadores_pessoas()
RETURNS TABLE (
  total              bigint,
  fisicas            bigint,
  juridicas          bigint,
  ativas             bigint,
  inativas           bigint,
  cnpj_alfanumerico  bigint,
  servidores         bigint
)
LANGUAGE sql
STABLE
AS $$
  SELECT count(*),
         count(*) FILTER (WHERE pess_tip_pessoa = 'F'),
         count(*) FILTER (WHERE pess_tip_pessoa = 'J'),
         count(*) FILTER (WHERE sta_ativo = 'S'),
         count(*) FILTER (WHERE sta_ativo = 'N'),
         count(*) FILTER (WHERE pess_num_cgc ~ '[A-Z]'),
         count(*) FILTER (WHERE sta_servidor = 'S')
    FROM sirf.rf_pessoas
$$;

COMMENT ON FUNCTION sirf.fn_indicadores_pessoas() IS
  'Totais do cadastro de Pessoas (API de integração e assistente de IA).';

-- Conferência rápida
SELECT * FROM sirf.fn_indicadores_pessoas();
