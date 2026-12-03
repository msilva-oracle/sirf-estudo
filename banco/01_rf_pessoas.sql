-- =============================================================================
-- 01_rf_pessoas.sql  -  Cria a RF_PESSOAS no PostgreSQL
-- Origem: SIRF_CIDADE.RF_PESSOAS (Oracle). Rode depois do 00_drop_pessoas.sql.
--
-- Mesmos nomes de tabela e colunas do Oracle (em minúsculas), sem as duplicadas:
--   PESS_NUM_CGC_OLD, PESS_NUM_CGC_NEW          -> ficou só pess_num_cgc
--   PESS_TELEFONE_RESIDENCIAL/COMERCIAL/CELULAR -> ficaram cara_tel_* (usados na página 17)
--   PESS_EMAIL                                  -> ficou cara_email
--   PESS_DAT_NASCIMENTO                         -> ficou cara_data_nascimento
--   PESS_PROFISSAO                              -> ficou cara_profissao
--   PESS_NATURALIDADE                           -> ficou cara_naturalidade
--   PESS_ESTADO_CIVIL                           -> ficou cara_estado_civil
--   CARA_PAIS                                   -> ficou pess_nacionalidade
--   CARA_DES_SSP                                -> ficou pess_nom_orgao (órgão expedidor do RG)
--   CARA_STA_DESATIVADO                         -> ficou sta_ativo
--   CARA_DATA_CADASTRO                          -> ficou cara_dat_inclusao
--
-- Diferenças em relação ao Oracle (correções):
--   * CPF e CNPJ são texto (o CPF era NUMBER e perdia os zeros à esquerda);
--   * CPF/CNPJ únicos, inclusive na alteração, e dígito verificador conferido pelo banco;
--   * quantidade de imóveis é número (era VARCHAR2);
--   * auditoria preenchida pelo banco e histórico campo a campo sem as falhas da trigger antiga.
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS sirf;
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA public;   -- busca por parte do nome

SET search_path TO sirf, public;

-- -----------------------------------------------------------------------------
-- Funções de CPF/CNPJ (porte do PACK_SIRF.FNC_VALIDA_CGCCPF, com CNPJ alfanumérico)
-- -----------------------------------------------------------------------------
-- Remove máscara e espaços e passa para maiúsculas: '12.abc.345/01de-35' -> '12ABC34501DE35'
CREATE OR REPLACE FUNCTION sirf.normaliza_documento(p_doc text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT NULLIF(upper(regexp_replace(p_doc, '[^0-9A-Za-z]', '', 'g')), '');
$$;

-- Recebe os 9 primeiros dígitos do CPF e devolve os 2 dígitos verificadores
CREATE OR REPLACE FUNCTION sirf.cpf_calcula_dv(p_base text)
RETURNS text LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
  v_soma int := 0;
  v_resto int;
  v_dv1 int;
  v_dv2 int;
BEGIN
  IF p_base !~ '^[0-9]{9}$' THEN
    RETURN NULL;
  END IF;

  FOR i IN 1..9 LOOP
    v_soma := v_soma + substr(p_base, i, 1)::int * (11 - i);
  END LOOP;
  v_resto := v_soma % 11;
  v_dv1 := CASE WHEN v_resto < 2 THEN 0 ELSE 11 - v_resto END;

  v_soma := 0;
  FOR i IN 1..9 LOOP
    v_soma := v_soma + substr(p_base, i, 1)::int * (12 - i);
  END LOOP;
  v_soma := v_soma + v_dv1 * 2;
  v_resto := v_soma % 11;
  v_dv2 := CASE WHEN v_resto < 2 THEN 0 ELSE 11 - v_resto END;

  RETURN v_dv1::text || v_dv2::text;
END;
$$;

CREATE OR REPLACE FUNCTION sirf.cpf_valido(p_cpf text)
RETURNS boolean LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT p_cpf ~ '^[0-9]{11}$'
     AND p_cpf !~ '^([0-9])\1{10}$'                       -- rejeita 000..., 111..., etc.
     AND right(p_cpf, 2) = sirf.cpf_calcula_dv(left(p_cpf, 9));
$$;

-- Recebe os 12 primeiros caracteres do CNPJ (numérico ou alfanumérico) e devolve os 2 DVs
CREATE OR REPLACE FUNCTION sirf.cnpj_calcula_dv(p_base text)
RETURNS text LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
  c_pesos1 constant int[] := ARRAY[5,4,3,2,9,8,7,6,5,4,3,2];
  c_pesos2 constant int[] := ARRAY[6,5,4,3,2,9,8,7,6,5,4,3,2];
  v_base  text := upper(p_base);
  v_soma  int := 0;
  v_resto int;
  v_dv1   int;
  v_dv2   int;
BEGIN
  IF v_base !~ '^[0-9A-Z]{12}$' THEN
    RETURN NULL;
  END IF;

  FOR i IN 1..12 LOOP
    v_soma := v_soma + (ascii(substr(v_base, i, 1)) - 48) * c_pesos1[i];
  END LOOP;
  v_resto := v_soma % 11;
  v_dv1 := CASE WHEN v_resto < 2 THEN 0 ELSE 11 - v_resto END;

  v_base := v_base || v_dv1::text;
  v_soma := 0;
  FOR i IN 1..13 LOOP
    v_soma := v_soma + (ascii(substr(v_base, i, 1)) - 48) * c_pesos2[i];
  END LOOP;
  v_resto := v_soma % 11;
  v_dv2 := CASE WHEN v_resto < 2 THEN 0 ELSE 11 - v_resto END;

  RETURN v_dv1::text || v_dv2::text;
END;
$$;

CREATE OR REPLACE FUNCTION sirf.cnpj_valido(p_cnpj text)
RETURNS boolean LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT p_cnpj ~ '^[0-9A-Z]{12}[0-9]{2}$'                 -- DVs são sempre numéricos
     AND p_cnpj !~ '^([0-9])\1{13}$'
     AND right(p_cnpj, 2) = sirf.cnpj_calcula_dv(left(p_cnpj, 12));
$$;

-- Formata para exibição: CPF 999.999.999-99 / CNPJ XX.XXX.XXX/XXXX-99
CREATE OR REPLACE FUNCTION sirf.formata_documento(p_doc text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT CASE length(p_doc)
           WHEN 11 THEN regexp_replace(p_doc, '^(.{3})(.{3})(.{3})(.{2})$', '\1.\2.\3-\4')
           WHEN 14 THEN regexp_replace(p_doc, '^(.{2})(.{3})(.{3})(.{4})(.{2})$', '\1.\2.\3/\4-\5')
           ELSE p_doc
         END;
$$;

-- Usuário que está operando: a API informa com set_config('app.usuario', ...),
-- como o v('APP_USER') do APEX. Direto pelo banco, vale o usuário do PostgreSQL.
CREATE OR REPLACE FUNCTION sirf.usuario_atual()
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('app.usuario', true), ''), current_user);
$$;

-- -----------------------------------------------------------------------------
-- Tabela
-- -----------------------------------------------------------------------------
CREATE TABLE sirf.rf_pessoas (
  id                          bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  pess_nom_pessoa             varchar(250)  NOT NULL,
  pess_num_cpf                char(11),
  pess_num_cgc                char(14),
  pess_num_rg                 varchar(20),
  pess_nom_orgao              varchar(30),
  pess_nom_uf                 char(2),
  pess_nom_fantasia           varchar(100),
  pess_nom_apelido            varchar(100),
  pess_tip_pessoa             char(1)       NOT NULL,
  pess_des_observacao         varchar(255),
  pess_tip_cartorio           integer,
  pess_tip_contribuinte       integer,
  pess_nacionalidade          varchar(100),
  pess_cutis                  varchar(100),   -- LGPD: dado sensível, avaliar se é necessário
  cara_pagina_web             varchar(100),
  cara_data_nascimento        date,
  cara_categoria_prof         varchar(100),
  cara_pis_pasep              varchar(100),
  cara_titulo_eleitoral       varchar(100),
  cara_profissao              varchar(100),
  cara_banco                  varchar(100),
  cara_sta_banco              char(1),
  cara_sta_enderecoinvalido   char(1),
  cara_sta_profissional       char(1),
  cara_estado_civil           varchar(100),
  cara_nome_pai               varchar(100),
  cara_cpf_pai                char(11),
  cara_rg_pai                 varchar(100),
  cara_nome_mae               varchar(100),
  cara_cpf_mae                char(11),
  cara_rg_mae                 varchar(100),
  cara_sexo                   varchar(100),
  cara_sta_estrangeiro        char(1),
  cara_cidade_estrangeira     varchar(100),
  cara_pais_estrangeiro       varchar(100),
  cara_doc_estrangeiro        varchar(100),
  cara_naturalidade           varchar(100),
  cara_escolaridade           varchar(50),
  cara_data_obito             date,
  cara_num_cnh                varchar(50),
  cara_num_ctps               varchar(50),
  cara_num_orgao_classe       varchar(50),
  cara_nom_orgao_classe       varchar(50),
  cara_inscr_estadual         varchar(30),
  cara_inscr_municipal        varchar(30),
  cara_capit_social           numeric(15,2),
  cara_porte_empresa          varchar(30),
  polo_passivo_exec           char(1),
  cara_cod_anterior           bigint,
  cara_qtd_imoveis            integer,
  cara_qtd_empresas           integer,
  cara_nu_ord_classe          integer,
  cara_tel_celular            varchar(20),
  cara_tel_residencial        varchar(20),
  cara_tel_comercial          varchar(20),
  cara_tel_contato            varchar(20),
  cara_email                  varchar(254),
  cara_orgao_competente       varchar(100),
  cara_nr_orgao               varchar(100),
  cara_dat_orgao              date,
  sta_ativo                   char(1)       NOT NULL DEFAULT 'S',
  sta_servidor                char(1),
  cara_nom_usuario_inclusao   varchar(100)  NOT NULL DEFAULT current_user,
  cara_dat_inclusao           timestamptz   NOT NULL DEFAULT now(),
  cara_nom_usuario_alteracao  varchar(100),
  cara_dat_alteracao          timestamptz,

  CONSTRAINT ck_rf_pessoas_tipo        CHECK (pess_tip_pessoa IN ('F', 'J')),
  CONSTRAINT ck_rf_pessoas_ativo       CHECK (sta_ativo IN ('S', 'N')),
  CONSTRAINT ck_rf_pessoas_servidor    CHECK (sta_servidor IN ('S', 'N')),
  -- Física não tem CNPJ, jurídica não tem CPF
  CONSTRAINT ck_rf_pessoas_doc_tipo    CHECK ((pess_tip_pessoa = 'F' AND pess_num_cgc IS NULL)
                                           OR (pess_tip_pessoa = 'J' AND pess_num_cpf IS NULL)),
  -- O banco é a última barreira: documento inválido não entra nem por fora da tela
  CONSTRAINT ck_rf_pessoas_cpf         CHECK (pess_num_cpf IS NULL OR sirf.cpf_valido(pess_num_cpf)),
  CONSTRAINT ck_rf_pessoas_cnpj        CHECK (pess_num_cgc IS NULL OR sirf.cnpj_valido(pess_num_cgc)),
  CONSTRAINT ck_rf_pessoas_cpf_pai     CHECK (cara_cpf_pai IS NULL OR sirf.cpf_valido(cara_cpf_pai)),
  CONSTRAINT ck_rf_pessoas_cpf_mae     CHECK (cara_cpf_mae IS NULL OR sirf.cpf_valido(cara_cpf_mae)),
  CONSTRAINT ck_rf_pessoas_email       CHECK (cara_email IS NULL OR cara_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  CONSTRAINT ck_rf_pessoas_telefones   CHECK (coalesce(cara_tel_celular, '')     ~ '^[0-9]*$'
                                          AND coalesce(cara_tel_residencial, '') ~ '^[0-9]*$'
                                          AND coalesce(cara_tel_comercial, '')   ~ '^[0-9]*$'
                                          AND coalesce(cara_tel_contato, '')     ~ '^[0-9]*$')
);

COMMENT ON TABLE sirf.rf_pessoas IS 'Cadastro de pessoas físicas e jurídicas (contribuintes, responsáveis, empresas).';

-- Duplicidade bloqueada pelo banco, na inclusão e na alteração
CREATE UNIQUE INDEX ux_rf_pessoas_cpf  ON sirf.rf_pessoas (pess_num_cpf) WHERE pess_num_cpf IS NOT NULL;
CREATE UNIQUE INDEX ux_rf_pessoas_cnpj ON sirf.rf_pessoas (pess_num_cgc) WHERE pess_num_cgc IS NOT NULL;
-- Busca por parte do nome sem varrer a tabela inteira
CREATE INDEX ix_rf_pessoas_nome_trgm   ON sirf.rf_pessoas USING gin (pess_nom_pessoa gin_trgm_ops);
CREATE INDEX ix_rf_pessoas_nome        ON sirf.rf_pessoas (pess_nom_pessoa);

-- -----------------------------------------------------------------------------
-- Carimbo de inclusão/alteração (substitui os processos da página 17)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.trg_rf_pessoas_carimbo()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.cara_dat_inclusao          := now();
    NEW.cara_nom_usuario_inclusao  := sirf.usuario_atual();
    NEW.cara_dat_alteracao         := NULL;
    NEW.cara_nom_usuario_alteracao := NULL;
  ELSE
    NEW.cara_dat_inclusao          := OLD.cara_dat_inclusao;          -- inclusão não muda nunca
    NEW.cara_nom_usuario_inclusao  := OLD.cara_nom_usuario_inclusao;
    NEW.cara_dat_alteracao         := now();
    NEW.cara_nom_usuario_alteracao := sirf.usuario_atual();
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_rf_pessoas_carimbo
  BEFORE INSERT OR UPDATE ON sirf.rf_pessoas
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_rf_pessoas_carimbo();

-- -----------------------------------------------------------------------------
-- Histórico campo a campo (substitui TRG_ALTERACAO_PESSOAS + RF_LOG_ALTERACAO_PESSOA)
-- Correções: registra a inclusão; grava o código da pessoa também na exclusão;
-- cobre TODAS as colunas; guarda datas e números no formato original.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sirf.rf_pessoas_historico (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  pess_id     bigint       NOT NULL,     -- sem chave estrangeira: o histórico sobrevive à exclusão
  operacao    char(1)      NOT NULL,     -- I = inclusão, A = alteração, E = exclusão
  alteracoes  jsonb        NOT NULL,     -- {"coluna": {"de": valor_antigo, "para": valor_novo}}
  usuario     varchar(100) NOT NULL,
  data_hora   timestamptz  NOT NULL DEFAULT now(),
  CONSTRAINT ck_rf_pessoas_historico_operacao CHECK (operacao IN ('I', 'A', 'E'))
);

CREATE INDEX IF NOT EXISTS ix_rf_pessoas_historico_pessoa
  ON sirf.rf_pessoas_historico (pess_id, data_hora DESC);

CREATE OR REPLACE FUNCTION sirf.trg_rf_pessoas_historico()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  c_ignorar    constant text[] := ARRAY['cara_dat_inclusao', 'cara_nom_usuario_inclusao',
                                        'cara_dat_alteracao', 'cara_nom_usuario_alteracao'];
  v_antes      jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
  v_depois     jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
  v_alteracoes jsonb := '{}';
  v_campo      text;
  v_de         jsonb;
  v_para       jsonb;
BEGIN
  FOR v_campo IN SELECT jsonb_object_keys(coalesce(v_depois, v_antes)) LOOP
    CONTINUE WHEN v_campo = ANY (c_ignorar);
    v_de   := coalesce(v_antes  -> v_campo, 'null'::jsonb);
    v_para := coalesce(v_depois -> v_campo, 'null'::jsonb);
    IF v_de IS DISTINCT FROM v_para THEN
      v_alteracoes := v_alteracoes || jsonb_build_object(v_campo, jsonb_build_object('de', v_de, 'para', v_para));
    END IF;
  END LOOP;

  -- Salvar sem mudar nada não gera histórico
  IF v_alteracoes = '{}'::jsonb THEN
    RETURN NULL;
  END IF;

  INSERT INTO sirf.rf_pessoas_historico (pess_id, operacao, alteracoes, usuario)
  VALUES (CASE WHEN TG_OP = 'DELETE' THEN OLD.id ELSE NEW.id END,
          CASE TG_OP WHEN 'INSERT' THEN 'I' WHEN 'UPDATE' THEN 'A' ELSE 'E' END,
          v_alteracoes,
          sirf.usuario_atual());
  RETURN NULL;
END;
$$;

CREATE TRIGGER trg_rf_pessoas_historico
  AFTER INSERT OR UPDATE OR DELETE ON sirf.rf_pessoas
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_rf_pessoas_historico();
