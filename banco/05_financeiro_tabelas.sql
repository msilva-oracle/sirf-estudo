-- =============================================================================
-- 05_financeiro_tabelas.sql  -  Tabelas do SIRF_FINANCEIRO usadas pela PKG_OPERACOES
-- Origem: DDL exportado do Oracle (owner SIRF_FINANCEIRO). Mesmos nomes, em minúsculas.
--   NUMBER -> numeric | DATE -> timestamp(0) (o DATE do Oracle guarda hora) | CLOB -> text
-- Diferença: RF_RUBRICAS.GRUPO_FINANCEIRO ficou sem FK (RF_TIPO_GRUPO_FINANCEIRO não veio).
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS sirf_financeiro;
SET search_path TO sirf_financeiro, public;

-- Sequences: começam onde o Oracle está
CREATE SEQUENCE IF NOT EXISTS sirf_financeiro.s_rf_unificacao              START WITH 10075900;
CREATE SEQUENCE IF NOT EXISTS sirf_financeiro.s_rf_parcelas_lanc           START WITH 15446665;
CREATE SEQUENCE IF NOT EXISTS sirf_financeiro.s_rf_parcelas                START WITH 97009452;
CREATE SEQUENCE IF NOT EXISTS sirf_financeiro.s_rf_parcela_historicos      START WITH 784776200;
CREATE SEQUENCE IF NOT EXISTS sirf_financeiro.s_rf_parcela_composicao      START WITH 304610461;
CREATE SEQUENCE IF NOT EXISTS sirf_financeiro.s_rf_parcela_composicao_hist START WITH 991412382;

CREATE TABLE sirf_financeiro.rf_unificacao (
  id             bigint       NOT NULL,   -- NUMBER(10) no Oracle; bigint para o mobiliário poder apontar para cá
  identificacao  varchar(50)  NOT NULL,
  CONSTRAINT caun_pk PRIMARY KEY (id)
);

CREATE TABLE sirf_financeiro.rf_parametro_sirf (
  parametro  varchar(50),
  flag       numeric DEFAULT 1,
  descricao  varchar(200)
);

CREATE TABLE sirf_financeiro.rf_controle_numeracoes (
  identificacao  varchar(20) NOT NULL,
  ctrl1          numeric,
  ctrl2          numeric,
  ctrl3          numeric,
  ctrl4          numeric DEFAULT 0,
  sequencia      numeric DEFAULT 0 NOT NULL,
  CONSTRAINT conu_pk PRIMARY KEY (identificacao, ctrl1, ctrl2, ctrl3, ctrl4)
);

CREATE TABLE sirf_financeiro.rf_dias_nao_uteis (
  dia_nao_util  timestamp(0) NOT NULL,
  descricao     varchar(100) NOT NULL,
  CONSTRAINT dinu_pk PRIMARY KEY (dia_nao_util)
);

CREATE TABLE sirf_financeiro.rf_parcela_status (
  id                     varchar(3)  NOT NULL,
  descricao              varchar(60) NOT NULL,
  status                 varchar(1)  NOT NULL,
  considera_valor_pagto  varchar(1)  DEFAULT 'S',
  CONSTRAINT past_pk PRIMARY KEY (id)
);

CREATE TABLE sirf_financeiro.rf_rubricas (
  id                 numeric(10)  NOT NULL,
  descricao          varchar(255) NOT NULL,
  resumido           varchar(50)  NOT NULL,
  grupo_financeiro   numeric,
  sta_divida         varchar(1),
  sta_honorarios     varchar(1),
  codigo_financeiro  numeric,
  CONSTRAINT rubr_pk PRIMARY KEY (id)
);

CREATE TABLE sirf_financeiro.rf_rubricas_det (
  id                    numeric,
  rubr_id               numeric REFERENCES sirf_financeiro.rf_rubricas (id),
  codigo                numeric(5),
  codigo_divida         numeric(5),
  codigo_ajuizado       numeric(5),
  codigo_financeiro     numeric(5),
  descricao_financeiro  varchar(1000),
  data_inicio           timestamp(0),
  data_fim              timestamp(0),
  orca_id               numeric
);

CREATE TABLE sirf_financeiro.rf_tipo_tributo (
  id                           numeric(10)  NOT NULL,
  codigo                       numeric(5)   NOT NULL,
  descricao                    varchar(150) NOT NULL,
  inscreve_da                  varchar(1)   NOT NULL,
  tipo_tributo                 varchar(1)   DEFAULT 'T' NOT NULL,
  cod_arrecadador              numeric      NOT NULL,
  cod_convenio                 numeric      NOT NULL,
  cod_agencia                  numeric(6)   NOT NULL,
  cod_cedente                  numeric(10)  DEFAULT 0 NOT NULL,
  sta_visualiza_app            varchar(1)   DEFAULT 'S' NOT NULL,
  tipo_boleto                  varchar(1)   DEFAULT 'F' NOT NULL,
  tipo_inflacao                numeric      DEFAULT 1,
  recebe_apos_vencimento       varchar(1),
  boleto_valor_atualizado      varchar(1)   DEFAULT 'S' NOT NULL,
  correcao_acumulada           varchar(1)   DEFAULT 'N',
  cod_convenio_febraban        numeric(4),
  fund_legal                   text,
  cod_classificacao            varchar(100),
  cod_identificardor_febraban  numeric(1),
  reftranbb                    numeric(7),
  sta_taxa_selic               varchar(1),
  sta_parcelamento             varchar(1),
  inst_id                      numeric      DEFAULT 1,
  CONSTRAINT titr_pk PRIMARY KEY (id),
  CONSTRAINT cod_tributo_uk UNIQUE (codigo),
  CONSTRAINT tipo_boleto_ck CHECK (tipo_boleto IN ('F', 'B')),
  CONSTRAINT tipo_tributo_ck CHECK (tipo_tributo IN ('T', 'N'))
);

CREATE TABLE sirf_financeiro.rf_encargos (
  titr_id                   numeric(10)  NOT NULL,
  fase                      varchar(1)   NOT NULL,
  tipo_encargo              varchar(1)   NOT NULL,
  rubr_id                   numeric(10)  NOT NULL REFERENCES sirf_financeiro.rf_rubricas (id),
  dat_inicio_vigencia       timestamp(0) NOT NULL,
  dat_final_vigencia        timestamp(0),
  percentual                numeric      NOT NULL,
  percentual_limite         numeric      NOT NULL,
  p1                        numeric      DEFAULT 1 NOT NULL,
  p2                        numeric      DEFAULT 999999999999 NOT NULL,
  ajuste_anual              varchar(1),
  tip_ajuste_anual          varchar(1),
  ajuste_diario             varchar(1),
  calc_sobre_vlr_corrigido  varchar(1)   DEFAULT 'N',
  CONSTRAINT enca_pk PRIMARY KEY (titr_id, fase, tipo_encargo, dat_inicio_vigencia, p1)
);

CREATE TABLE sirf_financeiro.rf_indice_correcao (
  id                 numeric(10)  NOT NULL,
  dat_inicio         timestamp(0) NOT NULL,
  dat_final          timestamp(0),
  indice             numeric      NOT NULL,
  percentual_ajuste  numeric      NOT NULL,
  tipo_inflacao      numeric      DEFAULT 1,
  CONSTRAINT inco_pk PRIMARY KEY (id)
);
-- Não existe no Oracle: a busca do índice por data varria a tabela inteira a cada parcela
CREATE INDEX ix_indice_correcao_busca ON sirf_financeiro.rf_indice_correcao (tipo_inflacao, dat_inicio);

CREATE TABLE sirf_financeiro.rf_indice_selic (
  id               numeric(10)  NOT NULL,
  dia_referencia   timestamp(0) NOT NULL,
  ano_referencia   numeric(4)   NOT NULL,
  mes_referencia   numeric(2)   NOT NULL,
  valor            numeric      NOT NULL,
  incluido_em      timestamp(0),
  incluido_por     varchar(100),
  alterado_em      timestamp(0),
  alterado_por     varchar(100),
  CONSTRAINT inse_pk PRIMARY KEY (id),
  CONSTRAINT inse_uk UNIQUE (ano_referencia, mes_referencia)
);

CREATE TABLE sirf_financeiro.rf_ppi (
  id                            numeric(10)   NOT NULL,
  descricao                     varchar(500)  NOT NULL,
  dat_ini_vigencia              timestamp(0)  NOT NULL,
  dat_fim_vigencia              timestamp(0),
  numero_lei                    numeric(5),
  ano_lei                       numeric(4),
  resumo_explicativo            varchar(2000) NOT NULL,
  numero_max_parcelas           numeric(4)    NOT NULL,
  incide_selic                  varchar(1)    NOT NULL,
  vlr_min_pf                    numeric(6,2)  NOT NULL,
  vlr_min_pj                    numeric(6,2)  NOT NULL,
  dat_limite_origem             timestamp(0),
  sta_pode_vencido_apos_limite  varchar(1),
  dat_lei                       timestamp(0),
  CONSTRAINT rppi_pk PRIMARY KEY (id)
);

CREATE TABLE sirf_financeiro.rf_ppi_detalhes (
  id                    numeric(10)  NOT NULL,
  parcela_ini           numeric(4)   NOT NULL,
  parcela_fim           numeric(4)   NOT NULL,
  des_trib_principal    numeric(5,2) NOT NULL,
  des_trib_correcao     numeric(5,2) NOT NULL,
  des_trib_multa        numeric(5,2) NOT NULL,
  des_trib_juros        numeric(5,2) NOT NULL,
  des_trib_honorarios   numeric(5,2) NOT NULL,
  des_ntrib_principal   numeric(5,2) NOT NULL,
  des_ntrib_correcao    numeric(5,2) NOT NULL,
  des_ntrib_multa       numeric(5,2) NOT NULL,
  des_ntrib_juros       numeric(5,2) NOT NULL,
  des_ntrib_honorarios  numeric(5,2) NOT NULL,
  rppi_id               numeric(10)  NOT NULL REFERENCES sirf_financeiro.rf_ppi (id),
  CONSTRAINT ppde_pk PRIMARY KEY (id)
);

CREATE TABLE sirf_financeiro.rf_parcelas (
  id                        numeric(10)   NOT NULL,
  unif_id                   bigint        NOT NULL REFERENCES sirf_financeiro.rf_unificacao (id),
  past_id                   varchar(3)    NOT NULL REFERENCES sirf_financeiro.rf_parcela_status (id),
  status                    varchar(1)    NOT NULL,
  dat_status                timestamp(0)  NOT NULL,
  fase                      varchar(1)    NOT NULL,
  dat_fase                  timestamp(0)  NOT NULL,
  exercicio                 numeric(4)    NOT NULL,
  titr_id                   numeric(10)   NOT NULL REFERENCES sirf_financeiro.rf_tipo_tributo (id),
  num_lancamento            numeric(10)   NOT NULL,
  num_parcela               numeric(4)    NOT NULL,
  dat_lancamento            timestamp(0)  NOT NULL,
  vlr_lancamento            numeric       NOT NULL,
  tot_parcelas              numeric(4)    NOT NULL,
  dat_vencimento            timestamp(0)  NOT NULL,
  vlr_parcela               numeric       NOT NULL,
  vlr_pagamento             numeric       DEFAULT 0 NOT NULL,
  incluido_por              varchar(200)  NOT NULL,
  incluido_em               timestamp(0)  DEFAULT localtimestamp(0) NOT NULL,
  alterado_por              varchar(200),
  alterado_em               timestamp(0),
  acordo_lanc_id            numeric(10),
  rppi_id                   numeric(10)   REFERENCES sirf_financeiro.rf_ppi (id),
  vlr_parcela_original      numeric       NOT NULL,
  incide_selic              varchar(1)    DEFAULT 'N' NOT NULL,
  lanc_id                   numeric(10),
  acordo_numero             numeric(10),
  cda_ano                   numeric(4),
  cda_numero                numeric(10),
  livro                     numeric(4),
  cda_principal             numeric,
  cda_correcao              numeric,
  cda_multa                 numeric,
  cda_juros                 numeric,
  cda_dat_inscricao         timestamp(0),
  cda_principal_atu         numeric,
  cda_correcao_atu          numeric,
  cda_multa_atu             numeric,
  cda_juros_atu             numeric,
  cda_dat_enc_atu           timestamp(0),
  jud_numero                numeric(10),
  jud_ano                   numeric(4),
  jud_comarca               varchar(50),
  jud_foro                  varchar(50),
  jud_vara                  varchar(50),
  jud_tj_numero             varchar(50),
  jud_dat_judicial          timestamp(0),
  jud_dat_tribunal_justica  timestamp(0),
  jud_principal             numeric,
  jud_correcao              numeric,
  jud_multa                 numeric,
  jud_juros                 numeric,
  sta_cota_unica            varchar(1)    DEFAULT 'N' NOT NULL,
  cod_arrecadador           numeric(10),
  cod_convenio              numeric(15),
  identificacao_bancaria    numeric(20),
  cod_agencia               numeric(6),
  cod_cedente               numeric,
  bdam_numero               numeric(10),
  tipo_inflacao             numeric       DEFAULT 1,
  data_arquivo_baixa        timestamp(0),
  data_pagto                timestamp(0),
  data_credito              timestamp(0),
  seq_registro_baixa        numeric,
  lote_baixa                numeric,
  num_folha_cda             numeric,
  fund_legal                varchar(4000),
  num_proc_adm_cda          numeric,
  ano_proc_adm_cda          numeric(4),
  num_proc_adm_jud          numeric,
  ano_proc_adm_jud          numeric(4),
  sta_ajuiza_individual     numeric,
  cda_principal_totdiv      numeric,
  cda_correcao_totdiv       numeric,
  cda_multa_totdiv          numeric,
  cda_juros_totdiv          numeric,
  cda_dat_totdiv            timestamp(0),
  prot_numero               varchar(50),
  prot_ano                  varchar(50),
  prot_dat_protesto         timestamp(0),
  prot_local                varchar(200),
  pix_img_qr_cod            varchar(500),
  pix_qr_cod_base64         varchar(500),
  pix_link_location         varchar(400),
  data_cobranca             timestamp(0),
  usuario_cobranca          varchar(200),
  tipo_cobranca             varchar(1),
  data_prescricao           timestamp(0),
  CONSTRAINT parc_pk PRIMARY KEY (id),
  CONSTRAINT parc_fase_ck CHECK (fase IN ('N', 'D', 'E')),
  CONSTRAINT rf_parcelas_chk1 CHECK (status IN ('A', 'C', 'P', 'S', 'H'))
);
-- Índices de busca que a package usa (no Oracle podem existir com outro nome; conferir)
CREATE INDEX ix_parcelas_unif    ON sirf_financeiro.rf_parcelas (unif_id);
CREATE INDEX ix_parcelas_lanc    ON sirf_financeiro.rf_parcelas (lanc_id);
CREATE INDEX ix_parcelas_acordo  ON sirf_financeiro.rf_parcelas (acordo_lanc_id);
CREATE INDEX ix_parcelas_banco   ON sirf_financeiro.rf_parcelas (cod_arrecadador, cod_convenio, identificacao_bancaria);

CREATE TABLE sirf_financeiro.rf_parcela_composicao (
  id              numeric(10) NOT NULL,
  rubr_id         numeric(10) NOT NULL REFERENCES sirf_financeiro.rf_rubricas (id),
  valor           numeric     NOT NULL,
  parc_id         numeric(10) NOT NULL REFERENCES sirf_financeiro.rf_parcelas (id),
  fase            varchar(1)  DEFAULT 'N' NOT NULL,
  valor_original  numeric     NOT NULL,
  tipo_vinculo    varchar(1)  DEFAULT 'P' NOT NULL,
  CONSTRAINT paco_pk PRIMARY KEY (id)
);
CREATE INDEX ix_composicao_parc ON sirf_financeiro.rf_parcela_composicao (parc_id);

CREATE TABLE sirf_financeiro.rf_parcela_desconto (
  id               numeric(10)  NOT NULL,
  desconto         numeric(5,2) DEFAULT 0 NOT NULL,
  dat_inicio       timestamp(0) NOT NULL,
  dat_final        timestamp(0),
  aplicacao_em     varchar(1)   NOT NULL,
  processo_numero  numeric(10),
  processo_ano     numeric(4),
  incluido_por     varchar(200) NOT NULL,
  incluido_em      timestamp(0) DEFAULT localtimestamp(0) NOT NULL,
  alterado_por     varchar(200),
  alterado_em      timestamp(0),
  parc_id          numeric(10)  NOT NULL,
  CONSTRAINT pade_pk PRIMARY KEY (id)
);
CREATE INDEX ix_desconto_parc ON sirf_financeiro.rf_parcela_desconto (parc_id);

CREATE TABLE sirf_financeiro.rf_parcela_abatimentos (
  parc_id         numeric REFERENCES sirf_financeiro.rf_parcelas (id),
  aplicacao_em    varchar(1000),
  valor           numeric,
  acordo_lanc_id  numeric,
  pahi_id         numeric,
  CONSTRAINT abatimentos_unique UNIQUE (parc_id, aplicacao_em, acordo_lanc_id)
);

CREATE TABLE sirf_financeiro.rf_parcela_historicos (
  id                        numeric(10)   NOT NULL,
  dat_movimentacao          timestamp(0)  DEFAULT localtimestamp(0) NOT NULL,
  parc_id                   numeric(10)   REFERENCES sirf_financeiro.rf_parcelas (id),
  past_id                   varchar(3)    NOT NULL REFERENCES sirf_financeiro.rf_parcela_status (id),
  status                    varchar(1)    NOT NULL,
  dat_status                timestamp(0)  NOT NULL,
  fase                      varchar(1)    NOT NULL,
  dat_fase                  timestamp(0)  NOT NULL,
  unif_id                   bigint        NOT NULL REFERENCES sirf_financeiro.rf_unificacao (id),
  exercicio                 numeric(4)    NOT NULL,
  titr_id                   numeric(10)   NOT NULL REFERENCES sirf_financeiro.rf_tipo_tributo (id),
  num_lancamento            numeric(10)   NOT NULL,
  num_parcela               numeric(4)    NOT NULL,
  dat_lancamento            timestamp(0)  NOT NULL,
  vlr_lancamento            numeric       NOT NULL,
  tot_parcelas              numeric(4)    NOT NULL,
  dat_vencimento            timestamp(0)  NOT NULL,
  vlr_parcela               numeric       NOT NULL,
  vlr_pagamento             numeric       DEFAULT 0 NOT NULL,
  incluido_por              varchar(200)  NOT NULL,
  incluido_em               timestamp(0)  DEFAULT localtimestamp(0) NOT NULL,
  alterado_por              varchar(200),
  alterado_em               timestamp(0),
  anotacoes                 varchar(2000),
  acordo_lanc_id            numeric(10),
  rppi_id                   numeric(10),
  vlr_parcela_original      numeric       DEFAULT 0 NOT NULL,
  incide_selic              varchar(1)    DEFAULT 'N' NOT NULL,
  lanc_id                   numeric(10),
  acordo_numero             numeric(10),
  cda_ano                   numeric(4),
  cda_numero                numeric(10),
  livro                     numeric(4),
  cda_principal             numeric,
  cda_correcao              numeric,
  cda_multa                 numeric,
  cda_juros                 numeric,
  cda_dat_inscricao         timestamp(0),
  jud_numero                numeric,
  jud_ano                   numeric,
  jud_comarca               varchar(50),
  jud_foro                  varchar(50),
  jud_vara                  varchar(50),
  jud_tj_numero             varchar(50),
  jud_dat_judicial          timestamp(0),
  jud_dat_tribunal_justica  timestamp(0),
  jud_principal             numeric,
  jud_correcao              numeric,
  jud_multa                 numeric,
  jud_juros                 numeric,
  sta_cota_unica            varchar(1)    DEFAULT 'N' NOT NULL,
  cod_arrecadador           numeric(10),
  cod_convenio              numeric(15),
  identificacao_bancaria    numeric(20),
  cod_agencia               numeric(6),
  cod_cedente               numeric(10),
  bdam_numero               numeric(10),
  observacoes               varchar(4000),
  data_arquivo_baixa        timestamp(0),
  data_pagto                timestamp(0),
  data_credito              timestamp(0),
  seq_registro_baixa        numeric,
  lote_baixa                numeric,
  num_folha_cda             numeric,
  fund_legal                varchar(4000),
  ano_proc_adm_jud          varchar(4),
  num_proc_adm_jud          varchar(100),
  ano_proc_adm_cda          numeric(4),
  num_proc_adm_cda          numeric,
  prot_numero               varchar(50),
  prot_ano                  varchar(50),
  prot_dat_protesto         timestamp(0),
  prot_local                varchar(200),
  ano_proc_adm_cda_aux      numeric(4),
  pix_img_qr_cod            varchar(500),
  pix_qr_cod_base64         varchar(500),
  pix_link_location         varchar(400),
  data_cobranca             timestamp(0),
  usuario_cobranca          varchar(200),
  tipo_cobranca             varchar(1),
  data_prescricao           timestamp(0),
  CONSTRAINT pahi_pk PRIMARY KEY (id)
);
CREATE INDEX ix_historicos_parc   ON sirf_financeiro.rf_parcela_historicos (parc_id);
CREATE INDEX ix_historicos_acordo ON sirf_financeiro.rf_parcela_historicos (acordo_lanc_id);

CREATE TABLE sirf_financeiro.rf_parcela_composicao_hist (
  id              numeric(10) NOT NULL,
  rubr_id         numeric(10) NOT NULL REFERENCES sirf_financeiro.rf_rubricas (id),
  valor           numeric     NOT NULL,
  parc_id         numeric(10) NOT NULL REFERENCES sirf_financeiro.rf_parcelas (id),
  fase            varchar(1)  NOT NULL,
  valor_original  numeric     NOT NULL,
  tipo_vinculo    varchar(1)  NOT NULL,
  pahi_id         numeric(10) NOT NULL,
  CONSTRAINT pchi_pk PRIMARY KEY (id)
);
CREATE INDEX ix_composicao_hist_pahi ON sirf_financeiro.rf_parcela_composicao_hist (pahi_id);
