-- =============================================================================
-- 08_mobiliario.sql  -  Cadastro mobiliário no PostgreSQL (RASCUNHO PARA REVISÃO)
-- Origem: SIRF_SCARLOS (Oracle), páginas RF00155/158 (contribuintes),
--         RF00160/161 (atividades) e RF00212/213 (não estabelecidos).
-- Rode depois do 01_rf_pessoas.sql, dos 05 a 07 (financeiro) e do 04_rf_correspondencias.sql (a fazer).
--
-- Mesmos nomes de tabela e coluna do Oracle (em minúsculas), como na rf_pessoas.
--
-- Diferenças em relação ao Oracle (decisões e correções):
--   * IL_CONTRIBUINTES tem ~250 colunas no Oracle; aqui só as que as páginas 155/158 usam.
--     As outras (CARA_* de outras prefeituras) entram quando uma tela precisar delas.
--   * Razão social, fantasia, CPF e CNPJ saem da rf_pessoas (pess_id obrigatório).
--     No Oracle havia cópia em COTR_DES_RAZAO_SOCIAL/COTR_NUM_CNPJ e a VW_MOBILIARIO
--     escolhia com NVL; duas fontes para o mesmo dado = divergência garantida.
--   * Chaves estrangeiras ligadas (no Oracle várias estavam DISABLE/NOVALIDATE).
--   * O id do cadastro único continua vindo do financeiro (sirf_financeiro.obter_unificacao),
--     e contribuinte/não estabelecido usam o MESMO número (ID = CUNI_ID), como no APEX.
--   * Histórico campo a campo genérico (substitui TRG_ALTERACAO_MOBILIARIO e TRG_IL_ATIVIDADES,
--     que tinham falhas: campo errado gravado, valores trocados, variáveis sem limpar).
--   * Sem a integração NFE (NFE_SCARLOS), certidões e ficha Jasper nesta fase.
-- =============================================================================

SET search_path TO sirf, public;

-- O número do cadastro vem do financeiro: sirf_financeiro.obter_unificacao() e
-- sirf_financeiro.inserir_unificacao() (scripts 05 a 07, porte da PKG_OPERACOES).

-- -----------------------------------------------------------------------------
-- Domínios (RF_DOMINIOS): listas de valores das telas
-- -----------------------------------------------------------------------------
CREATE TABLE sirf.rf_dominios (
  domi_nom_tabela  varchar(100) NOT NULL,
  domi_nom_coluna  varchar(100) NOT NULL,
  domi_valor       varchar(100) NOT NULL,
  domi_des_campo   varchar(200) NOT NULL,
  -- No Oracle não havia chave: CARA_TIPO_TRIBUTO tem o valor 0012 repetido 4 vezes
  -- (ISENTO, ESTIMATIVA, NÃO INCIDENTE, SIMPLES NACIONAL - ISS FIXO). Aqui não passa.
  CONSTRAINT pk_rf_dominios PRIMARY KEY (domi_nom_tabela, domi_nom_coluna, domi_valor)
);

-- Descrição de um valor (porte do PACK_SIRF.FNC_DOMINIO)
CREATE OR REPLACE FUNCTION sirf.fnc_dominio(p_tabela text, p_coluna text, p_valor text)
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT domi_des_campo
    FROM sirf.rf_dominios
   WHERE domi_nom_tabela = upper(p_tabela)
     AND domi_nom_coluna = upper(p_coluna)
     AND domi_valor      = p_valor;
$$;

-- -----------------------------------------------------------------------------
-- Histórico genérico campo a campo (mesmo formato da rf_pessoas_historico)
-- -----------------------------------------------------------------------------
CREATE TABLE sirf.rf_historico (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tabela       varchar(60)  NOT NULL,
  registro_id  bigint       NOT NULL,     -- sem FK: o histórico sobrevive à exclusão
  operacao     char(1)      NOT NULL,
  alteracoes   jsonb        NOT NULL,     -- {"coluna": {"de": ..., "para": ...}}
  usuario      varchar(100) NOT NULL,
  data_hora    timestamptz  NOT NULL DEFAULT now(),
  CONSTRAINT ck_rf_historico_operacao CHECK (operacao IN ('I', 'A', 'E'))
);
CREATE INDEX ix_rf_historico_registro ON sirf.rf_historico (tabela, registro_id, data_hora DESC);

CREATE OR REPLACE FUNCTION sirf.trg_historico()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  c_ignorar    constant text[] := ARRAY['incluido_por', 'incluido_em', 'alterado_por', 'alterado_em',
                                        'logo_contribuinte'];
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

  IF v_alteracoes = '{}'::jsonb THEN
    RETURN NULL;
  END IF;

  INSERT INTO sirf.rf_historico (tabela, registro_id, operacao, alteracoes, usuario)
  VALUES (TG_TABLE_NAME,
          (coalesce(v_depois, v_antes) ->> 'id')::bigint,
          CASE TG_OP WHEN 'INSERT' THEN 'I' WHEN 'UPDATE' THEN 'A' ELSE 'E' END,
          v_alteracoes,
          sirf.usuario_atual());
  RETURN NULL;
END;
$$;

-- Carimbo de inclusão/alteração reutilizável
CREATE OR REPLACE FUNCTION sirf.trg_carimbo()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.incluido_em  := now();
    NEW.incluido_por := sirf.usuario_atual();
    NEW.alterado_em  := NULL;
    NEW.alterado_por := NULL;
  ELSE
    NEW.incluido_em  := OLD.incluido_em;
    NEW.incluido_por := OLD.incluido_por;
    NEW.alterado_em  := now();
    NEW.alterado_por := sirf.usuario_atual();
  END IF;
  RETURN NEW;
END;
$$;

-- =============================================================================
-- ATIVIDADES (páginas 160/161)
-- =============================================================================
CREATE TABLE sirf.il_grupos_atividades (
  id              bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  grup_des_grupo  varchar(300) NOT NULL
);

CREATE TABLE sirf.rf_lista_servicos (            -- lista de serviços do ISS (LC 116)
  id                bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  svtb_des_servico  varchar(300) NOT NULL,       -- código do item, ex.: '7.02'
  descricao         varchar(1800),
  aliquota_issqn    numeric(7,4),
  issqn_fixo        numeric(15,2),
  CONSTRAINT uk_rf_lista_servicos_codigo UNIQUE (svtb_des_servico)
);

CREATE TABLE sirf.il_atividades (
  id                      bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  ativ_cod_atividade      varchar(9)    NOT NULL,
  ativ_des_atividade      varchar(500)  NOT NULL,
  ativ_num_cnae           varchar(30),             -- preenchido = linha é CNAE, vazio = atividade municipal
  grat_id                 bigint        REFERENCES sirf.il_grupos_atividades,
  svtb_id                 bigint        REFERENCES sirf.rf_lista_servicos,
  ativ_perm_fora_munic    char(1)       NOT NULL,
  cara_valor              numeric(15,2),           -- Valor ISS (fixo)
  cara_aliquota           numeric(7,4),            -- Alíquota ISS
  cara_sta_classificacao  varchar(100),            -- domínio IL_ATIVIDADES.CARA_STA_CLASSIFICACAO
  cara_sta_incidencia     varchar(100),            -- domínio IL_ATIVIDADES.CARA_STA_INCIDENCIA
  taxa_transporte         numeric(15,2),           -- só para a atividade 4923001 (tela esconde nas outras)
  incluido_por            varchar(100)  NOT NULL DEFAULT current_user,
  incluido_em             timestamptz   NOT NULL DEFAULT now(),
  alterado_por            varchar(100),
  alterado_em             timestamptz,
  -- No APEX o código novo vinha de MAX()+1: dois usuários ao mesmo tempo geravam o mesmo
  CONSTRAINT uk_il_atividades_codigo UNIQUE (ativ_cod_atividade),
  CONSTRAINT ck_il_atividades_fora   CHECK (ativ_perm_fora_munic IN ('S', 'N'))
);
-- SVTB_DES_SERVICO_HIST (cópia do código do serviço) saiu: o histórico registra a troca de svtb_id.

CREATE TABLE sirf.il_sub_atividades (
  id                      bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  ativ_id                 bigint       NOT NULL REFERENCES sirf.il_atividades,
  ativ_cod_sub_atividade  varchar(4)   NOT NULL,
  sub_ativ_des_atividade  varchar(500) NOT NULL,
  CONSTRAINT uk_il_sub_atividades UNIQUE (ativ_id, ativ_cod_sub_atividade)
);

CREATE TRIGGER trg_il_atividades_carimbo  BEFORE INSERT OR UPDATE ON sirf.il_atividades
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_carimbo();
CREATE TRIGGER trg_il_atividades_historico AFTER INSERT OR UPDATE OR DELETE ON sirf.il_atividades
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_historico();

-- =============================================================================
-- CADASTRO ÚNICO e RESPONSÁVEIS
-- =============================================================================
CREATE TABLE sirf.rf_responsaveis_tipos (
  id                    bigint       PRIMARY KEY,     -- ids fixos: o código usa 41 (razão social)
  rest_des_vinculo      varchar(100) NOT NULL,
  rest_cod_origem       integer      NOT NULL,
  rest_cod_vinculo      integer,
  rest_sta_tributario   char(1),
  rest_sta_responsavel  integer
);

-- =============================================================================
-- CONTADOR
-- =============================================================================
CREATE TABLE sirf.il_contador (
  id                     bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  pess_id                bigint REFERENCES sirf.rf_pessoas,
  cont_num_crc           varchar(30),
  cont_nom_contador      varchar(100),
  incluido_por           varchar(100) NOT NULL DEFAULT current_user,
  incluido_em            timestamptz  NOT NULL DEFAULT now(),
  alterado_por           varchar(100),
  alterado_em            timestamptz
);
-- Saíram: CONT_NUM_CNPJ/CPF/razão/endereço (vêm da pessoa) e CONT_DES_SENHA
-- (senha em texto no cadastro do contador não vem para a stack nova).

-- =============================================================================
-- CONTRIBUINTES (páginas 155/158)
-- =============================================================================
CREATE TABLE sirf.il_contribuintes (
  id                            bigint       PRIMARY KEY,       -- = cuni_id, vem do financeiro
  cuni_id                       bigint       NOT NULL,
  pess_id                       bigint       NOT NULL REFERENCES sirf.rf_pessoas,
  corr_id                       bigint,                         -- FK no 04_rf_correspondencias
  cont_id                       bigint       REFERENCES sirf.il_contador,
  atit_id                       bigint       REFERENCES sirf.il_atividades,  -- atividade principal
  cotr_id_matriz                bigint       REFERENCES sirf.il_contribuintes,

  -- Identificação
  cotr_num_inscricao_municipal  varchar(30),
  contr_num_inscr_antiga        varchar(30),
  cotr_num_ex_oficio            integer,
  cotr_num_inscricao_estadual   varchar(30),
  cotr_cod_giss                 bigint,
  cotr_id_fic                   bigint,
  sta_siaf                      char(1),

  -- Classificação (domínios IL_CONTRIBUINTES.*)
  cotr_tip_contribuinte         integer      NOT NULL,
  cotr_tip_tributacao           smallint     NOT NULL,
  cotr_sta_estabelecido         char(1)      NOT NULL,
  cotr_tip_estabelecimento      char(1),
  cotr_reg_tributario           varchar(2),
  cotr_sta_provisorio           char(1),
  cotr_sta_suspenso             char(1),
  cotr_sta_mei                  char(1)      NOT NULL DEFAULT 'N',
  cotr_sta_simei                char(1),
  cara_natureza_juridica        varchar(10),
  cara_tipo_tributo             varchar(10),

  -- Datas
  cotr_dat_inclusao             date         NOT NULL DEFAULT current_date,
  cotr_dat_abertura             date         NOT NULL,
  cotr_dat_encerramento         date,
  cotr_dat_suspensao            date,
  cotr_dat_validade             date,
  cotr_dat_cong_debito          date,
  cara_dt_reg_trib_ini          date,
  cara_dt_reg_trib_fim          date,

  -- Contato e outros
  cotr_des_email                varchar(254),
  cotr_ativ_livre               varchar(2000),
  cotr_vlr_capital              numeric(17,2),
  capital_social                numeric(17,2),
  cotr_area_utilizada           numeric(12,2),

  -- Características (região "Características" da página 158)
  cara_alvara                   varchar(10),
  cara_alvara_func              varchar(100),
  cara_area_construida          numeric(12,2),
  cara_area_ocupada             numeric(12,2),
  cara_area_propaganda          numeric(12,2),
  cara_area_terreno             numeric(12,2),
  cara_cgc_matriz               varchar(14),
  cara_des_declaracao           varchar(100),
  cara_end_referencia           varchar(100),
  cara_horario_funcionamento    varchar(10),
  cara_local_registro           char(1),
  cara_num_registro             varchar(100),   -- no Oracle havia CARA_NUM_REGISTRO e CARA_NUMERO_REGISTRO,
  cara_dat_registro             date,           -- CARA_DAT_REGISTRO e CARA_DATA_REGISTRO: ficou um par só
  cara_num_incra                varchar(30),
  cara_nivel_instrucao          varchar(10),
  cara_orgao_classe             varchar(100),
  cara_num_reg_orgao_classe     varchar(100),
  cara_dat_reg_orgao_classe     date,
  cara_qtd_func                 integer,
  cara_qtd_propaganda           integer,
  cara_qtd_propr                integer,
  cara_sta_motivo_baixa         varchar(10),
  cara_sta_motivo_reativacao    varchar(100),
  cara_dat_reativacao           date,
  cara_num_proc_reativacao      integer,
  cara_ano_proc_reativacao      integer,
  cara_sta_via_rapida           varchar(10),
  cara_num_via_rapida           integer,
  cara_dat_via_rapida           date,
  cara_taxa_localizacao         varchar(10),
  cara_testada                  varchar(100),
  cara_tipo_imovel              char(1),

  logo_contribuinte             bytea,
  logo_mimetype                 varchar(100),
  logo_filename                 varchar(100),

  incluido_por                  varchar(100) NOT NULL DEFAULT current_user,
  incluido_em                   timestamptz  NOT NULL DEFAULT now(),
  alterado_por                  varchar(100),
  alterado_em                   timestamptz,

  CONSTRAINT uk_il_contribuintes_cuni     UNIQUE (cuni_id),
  CONSTRAINT ck_il_contribuintes_id_cuni  CHECK (id = cuni_id),
  CONSTRAINT ck_il_contribuintes_datas    CHECK (cotr_dat_encerramento IS NULL
                                              OR cotr_dat_encerramento >= cotr_dat_abertura),
  CONSTRAINT ck_il_contribuintes_regime   CHECK (cara_dt_reg_trib_fim IS NULL
                                              OR cara_dt_reg_trib_fim >= cara_dt_reg_trib_ini),
  CONSTRAINT ck_il_contribuintes_flags    CHECK (cotr_sta_mei IN ('S', 'N')
                                              AND coalesce(cotr_sta_simei, 'N') IN ('S', 'N')
                                              AND coalesce(cotr_sta_suspenso, 'N') IN ('S', 'N')),
  CONSTRAINT ck_il_contribuintes_email    CHECK (cotr_des_email IS NULL
                                              OR cotr_des_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  CONSTRAINT ck_il_contribuintes_matriz   CHECK (cara_cgc_matriz IS NULL OR sirf.cnpj_valido(cara_cgc_matriz))
);

-- No APEX a duplicidade era checada com TO_NUMBER, que quebra se houver letra
CREATE UNIQUE INDEX ux_il_contribuintes_inscricao
  ON sirf.il_contribuintes (cotr_num_inscricao_municipal) WHERE cotr_num_inscricao_municipal IS NOT NULL;
CREATE INDEX ix_il_contribuintes_pessoa ON sirf.il_contribuintes (pess_id);

-- Sequence da inscrição municipal (INSCRICAO_MOBILIARIA_SEQ). Ajustar o START
-- para o valor atual do Oracle.
CREATE SEQUENCE sirf.inscricao_mobiliaria_seq;

CREATE TABLE sirf.il_contribuintes_x_atividades (
  id                    bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  cotr_id               bigint  NOT NULL REFERENCES sirf.il_contribuintes ON DELETE CASCADE,
  ativ_id               bigint  REFERENCES sirf.il_atividades,
  subat_id              bigint  REFERENCES sirf.il_sub_atividades,
  cnae_id               bigint  REFERENCES sirf.il_atividades,
  ativ_sta_principal    char(1) NOT NULL DEFAULT 'N',
  coat_dat_inicio       date    NOT NULL,
  coat_dat_final        date,
  coat_obje_social      varchar(200),
  CONSTRAINT ck_coat_principal CHECK (ativ_sta_principal IN ('S', 'N')),
  CONSTRAINT ck_coat_datas     CHECK (coat_dat_final IS NULL OR coat_dat_final >= coat_dat_inicio),
  CONSTRAINT ck_coat_atividade CHECK (ativ_id IS NOT NULL OR cnae_id IS NOT NULL)
);
-- Só uma atividade principal em vigor por contribuinte
CREATE UNIQUE INDEX ux_coat_principal
  ON sirf.il_contribuintes_x_atividades (cotr_id)
  WHERE ativ_sta_principal = 'S' AND coat_dat_final IS NULL;

-- Local do estabelecimento. Tipos: C = correspondência, E = endereço digitado,
-- I = imóvel, L/S = segmento de logradouro. I/L/S dependem do imobiliário:
-- as colunas ficam, sem chave estrangeira, até o imobiliário existir aqui.
CREATE TABLE sirf.rf_contribuintes_locais (
  id                    bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  cotr_id               bigint       NOT NULL REFERENCES sirf.il_contribuintes ON DELETE CASCADE,
  colo_tip_local        char(1)      NOT NULL,
  pess_id               bigint       REFERENCES sirf.rf_pessoas,
  corr_id               bigint,                       -- FK no 04_rf_correspondencias
  imob_id               bigint,
  segm_id               bigint,
  logr_id               bigint,
  bair_id               bigint,
  colo_dat_inicio       date         NOT NULL,
  colo_dat_mudanca      date,
  colo_des_endereco     varchar(250),
  colo_num_endereco     varchar(10),
  colo_com_endereco     varchar(100),
  colo_num_apto         varchar(5),
  colo_num_bloco        varchar(10),
  colo_nom_bairro       varchar(150),
  colo_nom_cidade       varchar(100),
  colo_cod_uf           char(2),
  colo_num_cep_usuario  char(8),                      -- era NUMBER: perdia o zero à esquerda
  colo_num_ddd          varchar(3),
  colo_num_telefone     varchar(20),
  colo_num_ramal        varchar(10),
  colo_des_email        varchar(254),
  CONSTRAINT ck_colo_tipo  CHECK (colo_tip_local IN ('C', 'E', 'I', 'L', 'S')),
  CONSTRAINT ck_colo_datas CHECK (colo_dat_mudanca IS NULL OR colo_dat_mudanca >= colo_dat_inicio)
);
CREATE UNIQUE INDEX ux_colo_vigente
  ON sirf.rf_contribuintes_locais (cotr_id, colo_tip_local) WHERE colo_dat_mudanca IS NULL;

CREATE TABLE sirf.rf_regime_iss (
  id                   bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  cuni_id              bigint      NOT NULL,
  cotr_reg_tributario  varchar(2)  NOT NULL,          -- era NUMBER aqui e VARCHAR2 no contribuinte
  data_inicio          date        NOT NULL,
  data_fim             date,
  incluido_por         varchar(100) NOT NULL DEFAULT current_user,
  incluido_em          timestamptz  NOT NULL DEFAULT now(),
  alterado_por         varchar(100),
  alterado_em          timestamptz,
  CONSTRAINT uk_rf_regime_iss UNIQUE (cuni_id, cotr_reg_tributario, data_inicio),
  CONSTRAINT ck_rf_regime_iss_datas CHECK (data_fim IS NULL OR data_fim >= data_inicio)
);

CREATE TRIGGER trg_il_contribuintes_carimbo  BEFORE INSERT OR UPDATE ON sirf.il_contribuintes
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_carimbo();
CREATE TRIGGER trg_il_contribuintes_historico AFTER INSERT OR UPDATE OR DELETE ON sirf.il_contribuintes
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_historico();
CREATE TRIGGER trg_rf_regime_iss_carimbo BEFORE INSERT OR UPDATE ON sirf.rf_regime_iss
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_carimbo();
CREATE TRIGGER trg_il_contador_carimbo BEFORE INSERT OR UPDATE ON sirf.il_contador
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_carimbo();

-- =============================================================================
-- NÃO ESTABELECIDOS (páginas 212/213)
-- =============================================================================
CREATE TABLE sirf.rf_nao_estabelecido (
  id              bigint        PRIMARY KEY,           -- = cuni_id, vem do financeiro
  cuni_id         bigint        NOT NULL,
  pess_id         bigint        NOT NULL REFERENCES sirf.rf_pessoas,
  corr_id         bigint,                              -- FK no 04_rf_correspondencias
  gnes_cod_grupo  integer,
  nest_des_base   varchar(1000),
  incluido_por    varchar(100)  NOT NULL DEFAULT current_user,
  incluido_em     timestamptz   NOT NULL DEFAULT now(),
  alterado_por    varchar(100),
  alterado_em     timestamptz,
  CONSTRAINT uk_rf_nao_estabelecido_cuni  UNIQUE (cuni_id),
  CONSTRAINT uk_rf_nao_estabelecido_pess  UNIQUE (pess_id),   -- a LOV da 213 queria isso e errava a comparação
  CONSTRAINT ck_rf_nao_estabelecido_id    CHECK (id = cuni_id)
);

CREATE TRIGGER trg_rf_nao_estabelecido_carimbo  BEFORE INSERT OR UPDATE ON sirf.rf_nao_estabelecido
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_carimbo();
CREATE TRIGGER trg_rf_nao_estabelecido_historico AFTER INSERT OR UPDATE OR DELETE ON sirf.rf_nao_estabelecido
  FOR EACH ROW EXECUTE FUNCTION sirf.trg_historico();

-- =============================================================================
-- CADASTRO ÚNICO: o "número de cadastro" compartilhado entre módulos
-- =============================================================================
CREATE TABLE sirf.rf_cadastro_unico (
  id                          bigint       PRIMARY KEY,
  cuni_ref_chave_origem       varchar(255),           -- inscrição exibida (ex-ofício ou municipal, 7 dígitos)
  cotr_id                     bigint,
  nest_id                     bigint,
  imob_id                     bigint,                 -- imobiliário: futuro, sem FK por enquanto
  cuni_nom_usuario_inclusao   varchar(100) NOT NULL DEFAULT current_user,
  cuni_dat_atualizacao        timestamptz  NOT NULL DEFAULT now(),
  -- Cada número pertence a um único cadastro
  CONSTRAINT ck_rf_cadastro_unico_origem CHECK (num_nonnulls(cotr_id, nest_id, imob_id) = 1)
);

-- Referências cruzadas: verificadas no COMMIT, para a ordem dos INSERTs não importar
ALTER TABLE sirf.rf_cadastro_unico
  ADD CONSTRAINT fk_cuni_cotr FOREIGN KEY (cotr_id) REFERENCES sirf.il_contribuintes
      DEFERRABLE INITIALLY DEFERRED,
  ADD CONSTRAINT fk_cuni_nest FOREIGN KEY (nest_id) REFERENCES sirf.rf_nao_estabelecido
      DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE sirf.il_contribuintes
  ADD CONSTRAINT fk_cotr_cuni FOREIGN KEY (cuni_id) REFERENCES sirf.rf_cadastro_unico
      DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE sirf.rf_nao_estabelecido
  ADD CONSTRAINT fk_nest_cuni FOREIGN KEY (cuni_id) REFERENCES sirf.rf_cadastro_unico
      DEFERRABLE INITIALLY DEFERRED;
-- Todo número de cadastro tem de estar registrado no financeiro (no Oracle não havia
-- essa garantia: a página 158 gravava direto na RF_UNIFICACAO e a 213 usava a package)
ALTER TABLE sirf.rf_cadastro_unico
  ADD CONSTRAINT fk_cuni_unificacao FOREIGN KEY (id) REFERENCES sirf_financeiro.rf_unificacao
      DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE sirf.rf_regime_iss
  ADD CONSTRAINT fk_regime_cuni FOREIGN KEY (cuni_id) REFERENCES sirf.rf_cadastro_unico;

CREATE TABLE sirf.rf_responsaveis (
  id                  bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  cuni_id             bigint  NOT NULL REFERENCES sirf.rf_cadastro_unico,
  rest_id             bigint  NOT NULL REFERENCES sirf.rf_responsaveis_tipos,
  pess_id             bigint  NOT NULL REFERENCES sirf.rf_pessoas,
  corr_id             bigint,                          -- FK no 04_rf_correspondencias
  resp_dat_inicio     date    NOT NULL,
  resp_dat_final      date,
  resp_flg_pagto      char(1),
  resp_sta_subjudice  char(1),
  resp_flg_princ      char(1),
  CONSTRAINT ck_resp_datas CHECK (resp_dat_final IS NULL OR resp_dat_final >= resp_dat_inicio)
);
-- Um responsável vigente por tipo em cada cadastro
CREATE UNIQUE INDEX ux_resp_vigente
  ON sirf.rf_responsaveis (cuni_id, rest_id) WHERE resp_dat_final IS NULL;
-- RESP_ID em IL_CONTRIBUINTES saiu: o responsável vigente se acha por cuni_id + tipo.

-- =============================================================================
-- Carga dos domínios (exportados do SIRF_SCARLOS)
-- =============================================================================
INSERT INTO sirf.rf_dominios (domi_nom_tabela, domi_nom_coluna, domi_valor, domi_des_campo) VALUES
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '1', 'Comércio'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '10', 'Produtor'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '2', 'Indústria'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '3', 'Serviços'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '4', 'Indústria e Comércio'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '5', 'Indústria e Serviços'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '6', 'Filantrópicas'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '7', 'Comércio e Serviço'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '8', 'Órgão Público'),
  ('IL_ATIVIDADES', 'CARA_STA_CLASSIFICACAO', '9', 'Prestador de Serviço'),
  ('IL_ATIVIDADES', 'CARA_STA_INCIDENCIA', '1', 'Incide'),
  ('IL_ATIVIDADES', 'CARA_STA_INCIDENCIA', '2', 'Não Incide'),
  ('IL_CONTRIBUINTES', 'CARA_ALVARA', '0001', 'Sim'),
  ('IL_CONTRIBUINTES', 'CARA_ALVARA', '0002', 'Nao'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0001', '1-NORMAL'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0002', '2-PRORROGAÇÃO'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0003', '3-ANTECIPAÇÃO'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0004', '4-DOMINGOS E FERIADOS'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0005', '5-PRORROGAÇÃO E ANTECIPAÇÃO'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0006', '6-ANTECIPAÇÃO/DOMINGO'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0007', '7-PRORROGAÇÃO/DOMINGO'),
  ('IL_CONTRIBUINTES', 'CARA_HORARIO_FUNCIONAMENTO', '0008', '8-ANTEC./PRORROG/DOMINGO'),
  ('IL_CONTRIBUINTES', 'CARA_LOCAL_REGISTRO', 'C', 'Cartório'),
  ('IL_CONTRIBUINTES', 'CARA_LOCAL_REGISTRO', 'J', 'Junta Comercial'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1015', 'ORGAO PUBLICO DO PODER EXECUTIVO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1023', 'ORGAO PUBLICO DO PODER EXECUTIVO ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1031', 'ORGAO PUBLICO DO PODER EXECUTIVO MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1040', 'ORGAO PUBLICO DO PODER LEGISLATIVO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1058', 'ORGAO PUBLICO DO PODER LEGISLATIVO ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1066', 'ORGAO PUBLICO DO PODER LEGISLATIVO MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1074', 'ORGAO PUBLICO DO PODER JUDICIARIO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1082', 'ORGAO PUBLICO DO PODER JUDICIARIO ESTADUAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1104', 'AUTARQUIA FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1112', 'AUTARQUIA ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1120', 'AUTARQUIA MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1139', 'FUNDACAO PUBLICA DE DIREITO PUBLICO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1147', 'FUNDACAO PUBLICA DE DIREITO PUBLICO ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1155', 'FUNDACAO PUBLICA DE DIREITO PUBLICO MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1163', 'ORGAO PUBLICO AUTONOMO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1171', 'ORGAO PUBLICO AUTONOMO ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1180', 'ORGAO PUBLICO AUTONOMO MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1198', 'COMISSAO POLINACIONAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1210', 'CONSORCIO PUBLICO DE DIREITO PUBLICO (ASSOCIACAO PUBLICA)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1228', 'CONSORCIO PUBLICO DE DIREITO PRIVADO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1236', 'ESTADO OU DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1244', 'MUNICIPIO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1252', 'FUNDACAO PUBLICA DE DIREITO PRIVADO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1260', 'FUNDACAO PUBLICA DE DIREITO PRIVADO ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1279', 'FUNDACAO PUBLICA DE DIREITO PRIVADO MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1287', 'FUNDO PUBLICO DA  ADMINISTRACAO INDIRETA FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1295', 'FUNDO PUBLICO DA  ADMINISTRACAO INDIRETA ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1309', 'FUNDO PUBLICO DA  ADMINISTRACAO INDIRETA MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1317', 'FUNDO PUBLICO DA  ADMINISTRACAO DIRETA FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1325', 'FUNDO PUBLICO DA  ADMINISTRACAO DIRETA ESTADUAL OU DO DISTRITO FEDERAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1333', 'FUNDO PUBLICO DA  ADMINISTRACAO DIRETA MUNICIPAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '1341', 'UNIAO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2011', 'EMPRESA PUBLICA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2038', 'SOCIEDADE DE ECONOMIA MISTA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2046', 'SOCIEDADE ANONIMA ABERTA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2054', 'SOCIEDADE ANONIMA FECHADA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2062', 'SOCIEDADE EMPRESARIA LIMITADA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2070', 'SOCIEDADE EMPRESARIA EM NOME COLETIVO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2089', 'SOCIEDADE EMPRESARIA EM COMANDITA SIMPLES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2097', 'SOCIEDADE EMPRESARIA EM COMANDITA POR ACOES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2127', 'SOCIEDADE EM CONTA DE PARTICIPACAO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2135', 'EMPRESARIO (INDIVIDUAL)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2143', 'COOPERATIVA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2151', 'CONSORCIO DE SOCIEDADES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2160', 'GRUPO DE SOCIEDADES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2178', 'ESTABELECIMENTO, NO BRASIL, DE SOCIEDADE ESTRANGEIRA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2194', 'ESTABELECIMENTO, NO BRASIL, DE EMPRESA BINACIONAL ARGENTINOBRASILEIRA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2216', 'EMPRESA DOMICILIADA NO EXTERIOR'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2224', 'CLUBE/FUNDO DE INVESTIMENTO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2232', 'SOCIEDADE SIMPLES PURA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2240', 'SOCIEDADE SIMPLES LIMITADA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2259', 'SOCIEDADE SIMPLES EM NOME COLETIVO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2267', 'SOCIEDADE SIMPLES EM COMANDITA SIMPLES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2275', 'EMPRESA BINACIONAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2283', 'CONSORCIO DE EMPREGADORES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2291', 'CONSORCIO SIMPLES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2305', 'EMPRESA INDIVIDUAL DE RESPONSABILIDADE LIMITADA (DE NATUREZA EMPRESARIA)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2313', 'EMPRESA INDIVIDUAL DE RESPONSABILIDADE LIMITADA (DE NATUREZA SIMPLES)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2321', 'SOCIEDADE UNIPESSOAL DE ADVOGADOS'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2330', 'COOPERATIVAS DE CONSUMO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2348', 'EMPRESA SIMPLES DE INOVACAO INOVA SIMPLES'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '2356', 'INVESTIDOR NAO RESIDENTE'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3034', 'SERVICO NOTARIAL E REGISTRAL (CARTORIO)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3069', 'FUNDACAO PRIVADA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3077', 'SERVICO SOCIAL AUTONOMO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3085', 'CONDOMINIO EDILICIO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3107', 'COMISSAO DE CONCILIACAO PREVIA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3115', 'ENTIDADE DE MEDIACAO E ARBITRAGEM'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3131', 'ENTIDADE SINDICAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3204', 'ESTABELECIMENTO, NO BRASIL, DE FUNDACAO OU ASSOCIACAO ESTRANGEIRAS'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3212', 'FUNDACAO OU ASSOCIACAO DOMICILIADA NO EXTERIOR'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3220', 'ORGANIZACAO RELIGIOSA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3239', 'COMUNIDADE INDIGENA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3247', 'FUNDO PRIVADO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3255', 'ORGAO DE DIRECAO NACIONAL DE PARTIDO POLITICO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3263', 'ORGAO DE DIRECAO REGIONAL DE PARTIDO POLITICO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3271', 'ORGAO DE DIRECAO LOCAL DE PARTIDO POLITICO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3280', 'COMITE FINANCEIRO DE PARTIDO POLITICO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3298', 'FRENTE PLEBISCITARIA OU REFERENDARIA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3301', 'ORGANIZACAO SOCIAL (OS)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3310', 'DEMAIS CONDOMINIOS'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3328', 'PLANO DE BENEFICIOS DE PREVIDENCIA COMPLEMENTAR FECHADA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '3999', 'ASSOCIACAO PRIVADA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '4014', 'EMPRESA INDIVIDUAL IMOBILIARIA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '4022', 'SEGURADO ESPECIAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '4081', 'CONTRIBUINTE INDIVIDUAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '4090', 'CANDIDATO A CARGO POLITICO ELETIVO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '4111', 'LEILOEIRO'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '4120', 'PRODUTOR RURAL (PESSOA FISICA)'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '5010', 'ORGANIZACAO INTERNACIONAL'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '5029', 'REPRESENTACAO DIPLOMATICA ESTRANGEIRA'),
  ('IL_CONTRIBUINTES', 'CARA_NATUREZA_JURIDICA', '5037', 'OUTRAS INSTITUICOES EXTRATERRITORIAIS'),
  ('IL_CONTRIBUINTES', 'CARA_NIVEL_INSTRUCAO', '0000', '0-Nenhum'),
  ('IL_CONTRIBUINTES', 'CARA_NIVEL_INSTRUCAO', '0001', '1-Nível Superior'),
  ('IL_CONTRIBUINTES', 'CARA_NIVEL_INSTRUCAO', '0002', '2-Nível técnico'),
  ('IL_CONTRIBUINTES', 'CARA_NIVEL_INSTRUCAO', '0003', '3-Sem estabelecimento'),
  ('IL_CONTRIBUINTES', 'CARA_NIVEL_INSTRUCAO', '0004', '4-Com estabelecimento'),
  ('IL_CONTRIBUINTES', 'CARA_STA_MOTIVO_BAIXA', 'B', 'BLOQUEIO'),
  ('IL_CONTRIBUINTES', 'CARA_STA_MOTIVO_BAIXA', 'D', 'Suspensão 90 dias'),
  ('IL_CONTRIBUINTES', 'CARA_STA_MOTIVO_BAIXA', 'E', 'BAIXADA'),
  ('IL_CONTRIBUINTES', 'CARA_STA_MOTIVO_BAIXA', 'O', 'BLOQUEIO EX OFICIO'),
  ('IL_CONTRIBUINTES', 'CARA_STA_MOTIVO_BAIXA', '1', 'Reativação'),
  ('IL_CONTRIBUINTES', 'CARA_TAXA_LOCALIZACAO', '0001', 'Sim'),
  ('IL_CONTRIBUINTES', 'CARA_TAXA_LOCALIZACAO', '0002', 'Nao'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_IMOVEL', 'A', 'Apto'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_IMOVEL', 'C', 'Casa'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_IMOVEL', 'G', 'Galpão'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_IMOVEL', 'O', 'Outros'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_IMOVEL', 'S', 'Sala'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_TRIBUTO', '0001', 'ISS FIXO'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_TRIBUTO', '0004', 'ISS VARIÁVEL'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_TRIBUTO', '0009', 'MICROEMPREENDEDOR INDIVIDUAL'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_TRIBUTO', '0010', 'SIMPLES NACIONAL'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_TRIBUTO', '0011', 'IMUNE'),
  ('IL_CONTRIBUINTES', 'CARA_TIPO_TRIBUTO', '0012', 'ISENTO'),
  ('IL_CONTRIBUINTES', 'COTR_REG_TRIBUTARIO', '0', 'NAO INCIDENTE'),
  ('IL_CONTRIBUINTES', 'COTR_REG_TRIBUTARIO', '1', 'Variavel'),
  ('IL_CONTRIBUINTES', 'COTR_REG_TRIBUTARIO', '2', 'Estimativa'),
  ('IL_CONTRIBUINTES', 'COTR_REG_TRIBUTARIO', '3', 'Fixo'),
  ('IL_CONTRIBUINTES', 'COTR_STA_ESTABELECIDO', 'A', 'Ambulante'),
  ('IL_CONTRIBUINTES', 'COTR_STA_ESTABELECIDO', 'B', 'Banca de Jornal'),
  ('IL_CONTRIBUINTES', 'COTR_STA_ESTABELECIDO', 'F', 'Feirante'),
  ('IL_CONTRIBUINTES', 'COTR_STA_ESTABELECIDO', 'N', 'Não Estabelecido'),
  ('IL_CONTRIBUINTES', 'COTR_STA_ESTABELECIDO', 'P', 'Praça do Comércio'),
  ('IL_CONTRIBUINTES', 'COTR_STA_ESTABELECIDO', 'S', 'Com Estabelecimento'),
  ('IL_CONTRIBUINTES', 'COTR_STA_PROVISORIO', 'A', 'Auto Cadastro'),
  ('IL_CONTRIBUINTES', 'COTR_STA_PROVISORIO', 'E', 'Ex-Oficio'),
  ('IL_CONTRIBUINTES', 'COTR_STA_PROVISORIO', 'I', 'Inscrição'),
  ('IL_CONTRIBUINTES', 'COTR_STA_PROVISORIO', 'P', 'Inscrição Provisória'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '0', 'Física'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '1', 'Jurídica - Demais Empresas'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '10', 'Autarquia Municipal'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '11', 'Fundação Publica Federal'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '12', 'Fundação Publica Estadual'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '13', 'Fundação Publica Municipal'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '14', 'Sindicato'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '15', 'Associação'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '16', 'Igreja'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '17', 'Fundação'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '18', 'Condominio'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '19', 'Cooperativa'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '2', 'Jurídica - MEI'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '20', 'Produtor Rural'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '21', 'Produtor Rural De Economia Familiar'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '22', 'Uniprofissional'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '23', 'Estabelecimento de Crédito'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '3', 'Jurídica - ME'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '4', 'Jurídica - EPP'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '5', 'Orgão Publico Federal'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '6', 'Orgão Publico Estadual'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '7', 'Orgão Publico Municipal'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '8', 'Autarquia Federal'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_CONTRIBUINTE', '9', 'Autarquia Estadual'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_ESTABELECIMENTO', '1', 'Estabelec. Unico'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_ESTABELECIMENTO', '2', 'Matriz'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_ESTABELECIMENTO', '3', 'Filial'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_ESTABELECIMENTO', '4', 'Outros'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '10', 'Comercio Ambulante'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '11', 'Empresas De Fora'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '12', 'Prestadores de Serviços - Sem Estabelecimento - Superior'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '13', 'Prestadores de Serviços - Sem Estabelecimento - Técnico'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '14', 'Prestadores de Serviços - Com Estabelecimento'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '15', 'Prestadores de Serviços - Sem Estabelecimento - Outros'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '16', 'MEI'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '17', 'FIC'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '18', 'Transporte por Aplicativo'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '2', 'Industria'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '3', 'Comercio'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '4', 'Produtor'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '5', 'Estabelecimentos De Credito'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '6', 'Entidades Filantropicas'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '7', 'Terminal Eletronico Externo Nao Bancario'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '8', 'Terminal Eletr. Interior Nao Bancario'),
  ('IL_CONTRIBUINTES', 'COTR_TIP_TRIBUTACAO', '9', 'Torre P/ Telefonia Celular'),
  ('IL_CONTRIBUINTES_X_ATIVIDADES', 'ATIV_STA_PRINCIPAL', 'N', 'Não'),
  ('IL_CONTRIBUINTES_X_ATIVIDADES', 'ATIV_STA_PRINCIPAL', 'S', 'Sim'),
  ('RF_INSTITUICAO', 'INST_FLG_CONSTRUCAO', 'N', 'NAO'),
  ('RF_INSTITUICAO', 'INST_FLG_CONSTRUCAO', 'S', 'SIM');
-- PENDENTE: CARA_TIPO_TRIBUTO 0012 também aparece como ESTIMATIVA, NÃO INCIDENTE e
-- SIMPLES NACIONAL - ISS FIXO. Ficou só ISENTO; ver com a área qual código é cada um.
