-- =============================================================================
-- 02_usuarios.sql  -  Usuários e sessões de acesso ao sistema
-- Pode rodar mais de uma vez.
--
-- Usuário inicial:   login ADMIN   senha Sirf@2026
-- Troque a senha logo no primeiro uso (dentro da pasta backend):
--   python -m app.usuarios senha ADMIN
-- Para criar outros usuários:
--   python -m app.usuarios criar MARIA.SILVA "Maria da Silva"
-- =============================================================================

SET search_path TO sirf, public;

CREATE TABLE IF NOT EXISTS sirf.rf_usuarios (
  id                      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  usua_login              varchar(50)   NOT NULL,
  usua_nome               varchar(150)  NOT NULL,
  usua_senha_hash         varchar(200)  NOT NULL,   -- nunca a senha; só o hash PBKDF2
  usua_sta_ativo          char(1)       NOT NULL DEFAULT 'S',
  usua_dat_inclusao       timestamptz   NOT NULL DEFAULT now(),
  usua_dat_ultimo_acesso  timestamptz,
  CONSTRAINT ck_rf_usuarios_ativo CHECK (usua_sta_ativo IN ('S', 'N')),
  CONSTRAINT ck_rf_usuarios_login CHECK (usua_login = upper(usua_login))
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_rf_usuarios_login ON sirf.rf_usuarios (usua_login);

CREATE TABLE IF NOT EXISTS sirf.rf_sessoes (
  sess_token_hash     char(64)     PRIMARY KEY,     -- SHA-256 do token que está no navegador
  usua_id             bigint       NOT NULL REFERENCES sirf.rf_usuarios (id) ON DELETE CASCADE,
  sess_dat_criacao    timestamptz  NOT NULL DEFAULT now(),
  sess_dat_expiracao  timestamptz  NOT NULL
);

CREATE INDEX IF NOT EXISTS ix_rf_sessoes_usuario ON sirf.rf_sessoes (usua_id);

-- Usuário inicial (senha Sirf@2026)
INSERT INTO sirf.rf_usuarios (usua_login, usua_nome, usua_senha_hash)
VALUES ('ADMIN', 'Administrador',
        'pbkdf2_sha256$600000$P59QwjYFR+Ovaz4L651jRA==$tmL0a0WKvHKhZMsrBpjsW8M+gpiC3UkWG2OAfGkjSL8=')
ON CONFLICT (usua_login) DO NOTHING;
