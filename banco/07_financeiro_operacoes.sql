-- =============================================================================
-- 07_financeiro_operacoes.sql  -  Porte da SIRF_FINANCEIRO.PKG_OPERACOES para PostgreSQL
--
-- Regra do porte: MESMA lógica do Oracle, função por função, para o resultado poder
-- ser comparado com o do Oracle. Bugs encontrados ficam anotados com "BUG ORACLE" e
-- foram mantidos; a correção é um passo separado, com teste.
--
-- Como o PL/SQL virou PL/pgSQL:
--   * package            -> schema sirf_financeiro (o PostgreSQL não tem package)
--   * table_rubricas      -> array de sirf_financeiro.row_rubrica
--   * table_parametros    -> jsonb {parametro: flag}; ler com sirf_financeiro.par()
--   * table_sel_parcelas  -> numeric[]
--   * função PIPELINED    -> RETURNS SETOF row_parcela
--   * função BOOLEAN com parâmetros OUT -> função com OUT ... e "ok boolean" no fim
--   * ROLLBACK dentro da função -> bloco com EXCEPTION (desfaz só o que a função fez)
--   * COMMIT no meio      -> PROCEDURE (inscreve_da_geral, atualiza_divida, calc_divida_cda);
--                            nas funções o COMMIT saiu: quem confirma é quem chama
--   * DATE                -> timestamp(0) (o DATE do Oracle guarda hora)
--   * sysdate             -> sirf_financeiro.agora() (hora local da sessão: use
--                            timezone = 'America/Sao_Paulo' no banco/usuário)
--   * v('APP_USER')       -> sirf_financeiro.usuario_atual() (app.usuario, como no sirf)
--   * texto || NULL       -> concat(): no Oracle '' é NULL e concatenar NULL não apaga o texto
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS sirf_financeiro;
SET search_path TO sirf_financeiro, public;

DROP TYPE IF EXISTS sirf_financeiro.row_rubrica CASCADE;
DROP TYPE IF EXISTS sirf_financeiro.row_parcela CASCADE;

CREATE TYPE sirf_financeiro.row_rubrica AS (
  rubr_id       numeric,
  codigo        numeric,
  resumido      varchar(100),
  valor         numeric,
  fase          varchar(1),
  tipo_vinculo  varchar(1)
);

CREATE TYPE sirf_financeiro.row_parcela AS (
  id                          numeric,
  unif_id                     numeric,
  past_id                     varchar(3),
  situacao                    varchar(200),
  status                      varchar(3),
  dat_status                  timestamp(0),
  fase                        varchar(3),
  des_fase                    varchar(50),
  dat_fase                    timestamp(0),
  exercicio                   numeric,
  titr_id                     numeric,
  codigo_tributo              numeric,
  des_tributo                 varchar(150),
  num_lancamento              numeric,
  num_parcela                 numeric,
  identificacao_bancaria      varchar(100),
  dat_lancamento              timestamp(0),
  vlr_lancamento              numeric,
  tot_parcelas                numeric,
  dat_vencimento              timestamp(0),
  vlr_parcela                 numeric,
  vlr_pagamento               numeric,
  vlr_corrigido               numeric,
  vlr_correcao                numeric,
  vlr_multa                   numeric,
  vlr_juros                   numeric,
  vlr_honorarios              numeric,
  vlr_custas                  numeric,
  vlr_total                   numeric,
  acordo_numero               numeric,
  acordo_lanc_id              numeric,
  cda_ano                     numeric,
  cda_numero                  numeric,
  livro                       numeric,
  cda_principal               numeric,
  cda_correcao                numeric,
  cda_multa                   numeric,
  cda_juros                   numeric,
  cda_dat_inscricao           timestamp(0),
  jud_numero                  numeric,
  jud_ano                     numeric,
  jud_comarca                 varchar(50),
  jud_foro                    varchar(50),
  jud_vara                    varchar(50),
  jud_tj_numero               varchar(50),
  jud_dat_judicial            timestamp(0),
  jud_dat_tribunal_justica    timestamp(0),
  participa_acordo            varchar(1),
  participa_do_acordo_numero  numeric,
  sta_cota_unica              varchar(1),
  lanc_id                     numeric,
  tot_abatimento              numeric
);

-- -----------------------------------------------------------------------------
-- Utilitários de compatibilidade com o Oracle
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.agora()          -- sysdate
RETURNS timestamp(0) LANGUAGE sql STABLE AS $$ SELECT localtimestamp(0) $$;

CREATE OR REPLACE FUNCTION sirf_financeiro.hoje()           -- trunc(sysdate)
RETURNS timestamp(0) LANGUAGE sql STABLE AS $$ SELECT date_trunc('day', localtimestamp(0))::timestamp(0) $$;

CREATE OR REPLACE FUNCTION sirf_financeiro.usuario_atual()  -- nvl(v('APP_USER'), user)
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('app.usuario', true), ''), current_user);
$$;

-- data1 - data2 do Oracle: diferença em dias (com fração de hora)
CREATE OR REPLACE FUNCTION sirf_financeiro.dias(p_a timestamp, p_b timestamp)
RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
  SELECT extract(epoch FROM (p_a - p_b)) / 86400;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.ultimo_dia(p timestamp)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT p::date = (date_trunc('month', p) + interval '1 month - 1 day')::date;
$$;

-- ADD_MONTHS: se a data é o último dia do mês, o resultado também é o último dia
CREATE OR REPLACE FUNCTION sirf_financeiro.add_months(p_data timestamp, p_meses numeric)
RETURNS timestamp(0) LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
  v timestamp;
BEGIN
  IF p_data IS NULL OR p_meses IS NULL THEN
    RETURN NULL;
  END IF;
  v := p_data + make_interval(months => trunc(p_meses)::int);
  IF sirf_financeiro.ultimo_dia(p_data) THEN
    v := (date_trunc('month', v) + interval '1 month - 1 day')::date + p_data::time;
  END IF;
  RETURN v;
END;
$$;

-- MONTHS_BETWEEN com a mesma regra do Oracle (mês de 31 dias para a fração)
CREATE OR REPLACE FUNCTION sirf_financeiro.months_between(p_a timestamp, p_b timestamp)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
  v_meses numeric;
BEGIN
  IF p_a IS NULL OR p_b IS NULL THEN
    RETURN NULL;
  END IF;
  v_meses := (extract(year FROM p_a) - extract(year FROM p_b)) * 12
           + (extract(month FROM p_a) - extract(month FROM p_b));
  IF extract(day FROM p_a) = extract(day FROM p_b)
     OR (sirf_financeiro.ultimo_dia(p_a) AND sirf_financeiro.ultimo_dia(p_b)) THEN
    RETURN v_meses;
  END IF;
  RETURN v_meses + ((extract(day FROM p_a) - extract(day FROM p_b))
                    + (extract(epoch FROM p_a::time) - extract(epoch FROM p_b::time)) / 86400) / 31;
END;
$$;

-- t_parametros('X'): no Oracle, parâmetro que não existe dá NO_DATA_FOUND
CREATE OR REPLACE FUNCTION sirf_financeiro.par(p_parametros jsonb, p_nome text)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF p_parametros IS NULL OR NOT (p_parametros ? p_nome) THEN
    RAISE EXCEPTION 'Parametro % nao cadastrado em RF_PARAMETRO_SIRF', p_nome
      USING ERRCODE = 'no_data_found';
  END IF;
  RETURN (p_parametros ->> p_nome)::numeric;
END;
$$;

-- Tira da coleção as rubricas que não são de principal (o "t_rubricas.delete(i)" do Oracle)
CREATE OR REPLACE FUNCTION sirf_financeiro.rubricas_so_principal(p_rubricas sirf_financeiro.row_rubrica[])
RETURNS sirf_financeiro.row_rubrica[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
  v_ret sirf_financeiro.row_rubrica[] := '{}';
  rb    sirf_financeiro.row_rubrica;
BEGIN
  FOREACH rb IN ARRAY coalesce(p_rubricas, '{}') LOOP
    -- Oracle: "if tipo_vinculo != 'P' then delete" -> NULL não é apagado
    IF NOT coalesce(rb.tipo_vinculo <> 'P', false) THEN
      v_ret := v_ret || rb;
    END IF;
  END LOOP;
  RETURN v_ret;
END;
$$;

-- -----------------------------------------------------------------------------
-- Funções simples
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.valor_taxa_expediente(p_parc_id numeric)
RETURNS numeric LANGUAGE sql IMMUTABLE AS $$ SELECT 0::numeric $$;

CREATE OR REPLACE FUNCTION sirf_financeiro.arredonda(pn numeric)
RETURNS numeric LANGUAGE sql IMMUTABLE AS $$ SELECT round(pn, 2) $$;

CREATE OR REPLACE FUNCTION sirf_financeiro.add_erro(p_msg_erro text, p_mensagem text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_msg_erro IS NULL THEN p_mensagem
              ELSE concat(p_msg_erro, chr(13), p_mensagem) END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.obter_unificacao()
RETURNS numeric LANGUAGE sql VOLATILE AS $$
  SELECT nextval('sirf_financeiro.s_rf_unificacao')::numeric;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.inserir_unificacao(
  p_unif_id numeric, p_sistema text, OUT p_msg_erro text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_unif_exists numeric;
BEGIN
  SELECT count(1) INTO v_unif_exists FROM sirf_financeiro.rf_unificacao WHERE id = p_unif_id;
  IF v_unif_exists = 0 THEN
    INSERT INTO sirf_financeiro.rf_unificacao VALUES (p_unif_id, p_sistema);
    -- Oracle dava COMMIT aqui; no PostgreSQL quem confirma é quem chama
  ELSE
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel inserir unificador, favor gerar um novo.');
  END IF;
  ok := p_msg_erro IS NULL;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.obter_parametro(p_parametro text)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  v_ret numeric;
BEGIN
  SELECT flag INTO v_ret FROM sirf_financeiro.rf_parametro_sirf WHERE parametro = p_parametro;
  RETURN v_ret;   -- não achou: NULL, como o "when no_data_found then return null"
END;
$$;

-- table_parametros era "table of INTEGER": o valor é arredondado para inteiro
CREATE OR REPLACE FUNCTION sirf_financeiro.carrega_parametros()
RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT coalesce(jsonb_object_agg(parametro, round(flag::numeric)), '{}'::jsonb)
    FROM sirf_financeiro.rf_parametro_sirf;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_valor_abatimento(p_encargo numeric, p_valor_ab numeric)
RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN (p_encargo - p_valor_ab) < 0 THEN 0 ELSE p_encargo - p_valor_ab END;
$$;

-- -----------------------------------------------------------------------------
-- Dígitos verificadores
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.mod11(vp_numero text, vp_cod_arrecadador numeric)
RETURNS text LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  vl_multiplica   numeric := 1;
  vl_resulta      numeric := 0;
  vl_acumula      numeric := 0;
  vl_resto        numeric := 0;
  vl_retorno      numeric := 0;
  vl_auxilia      numeric := coalesce(length(vp_numero), 0);
  vl_numero       text    := btrim(vp_numero);
  vt_parametros   jsonb;
  v_param_digito  numeric;
  v_existe_param  numeric;
BEGIN
  vt_parametros := sirf_financeiro.carrega_parametros();

  SELECT count(1) INTO v_existe_param
    FROM sirf_financeiro.rf_parametro_sirf
   WHERE parametro = 'DIGITO_VERIFICADOR_BANCO_' || vp_cod_arrecadador;

  IF v_existe_param > 0 THEN
    v_param_digito := sirf_financeiro.par(vt_parametros, 'DIGITO_VERIFICADOR_BANCO_' || vp_cod_arrecadador);
  ELSE
    v_param_digito := sirf_financeiro.par(vt_parametros, 'DIGITO_VERIFICADOR_0');
  END IF;

  FOR c IN REVERSE vl_auxilia::int .. 1 LOOP
    vl_resulta := substr(vl_numero, c, 1)::numeric;
    IF vl_multiplica = 9 THEN
      vl_multiplica := 2;
    ELSE
      vl_multiplica := vl_multiplica + 1;
    END IF;
    vl_acumula := vl_acumula + (vl_resulta * vl_multiplica);
  END LOOP;

  vl_resto   := mod(vl_acumula, 11);
  vl_retorno := 11 - vl_resto;

  IF (v_param_digito = 1 AND (vl_retorno = 0 OR vl_retorno >= 10)) THEN
    vl_retorno := 1;
  ELSIF vl_retorno > 9 THEN
    vl_retorno := 0;
  END IF;
  RETURN vl_retorno::text;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.mod11_dg(vp_numero text, vp_cod_arrecadador numeric)
RETURNS text LANGUAGE plpgsql STABLE AS $$
DECLARE
  vl_multiplica     numeric := 1;
  vl_resulta        numeric := 0;
  vl_acumula        numeric := 0;
  vl_resto          numeric := 0;
  vl_retorno        numeric := 0;
  vl_auxilia        numeric := coalesce(length(vp_numero), 0);
  vl_numero         text    := btrim(vp_numero);
  v_param_digito_dg numeric;
BEGIN
  v_param_digito_dg := sirf_financeiro.par(sirf_financeiro.carrega_parametros(), 'DIGITO_VERIFICADOR_0');

  FOR c IN REVERSE vl_auxilia::int .. 1 LOOP
    vl_resulta := substr(vl_numero, c, 1)::numeric;
    IF vl_multiplica = 9 THEN
      vl_multiplica := 2;
    ELSE
      vl_multiplica := vl_multiplica + 1;
    END IF;
    vl_acumula := vl_acumula + (vl_resulta * vl_multiplica);
  END LOOP;

  vl_resto   := mod(vl_acumula, 11);
  vl_retorno := 11 - vl_resto;

  IF (v_param_digito_dg = 1 AND (vl_retorno = 0 OR vl_retorno >= 10)) THEN
    vl_retorno := 1;
  ELSIF vl_retorno > 9 THEN
    vl_retorno := 0;
  END IF;
  RETURN vl_retorno::text;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.mod10(p_numero text)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
  v_soma   numeric := 0;
  v_cont   numeric := 0;
  v_compr  numeric := length(p_numero);
  v_digito numeric;
  v_aux    numeric;
BEGIN
  IF p_numero IS NULL THEN
    RETURN NULL;
  END IF;
  LOOP
    v_cont := v_cont + 1;
    EXIT WHEN v_cont > v_compr;
    v_aux := (mod(v_cont, 2) + 1) * substr(p_numero, (v_compr - v_cont + 1)::int, 1)::numeric;
    IF v_aux < 10 THEN
      v_soma := v_soma + v_aux;
    ELSE
      v_soma := v_soma + substr(v_aux::text, 1, 1)::numeric + substr(v_aux::text, 2, 1)::numeric;
    END IF;
  END LOOP;
  v_digito := 10 - mod(v_soma, 10);
  IF v_digito >= 10 THEN
    v_digito := 0;
  END IF;
  RETURN v_digito::text;
END;
$$;
-- =============================================================================
-- Histórico, composição, numeração e cálculo de encargos
-- =============================================================================

CREATE OR REPLACE FUNCTION sirf_financeiro.incluir_historico(
  p_parc_id numeric, p_anotacoes text, p_observacoes text DEFAULT NULL,
  OUT p_pahi_id numeric, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_pahi_id numeric;
BEGIN
  ok := false;
  INSERT INTO sirf_financeiro.rf_parcela_historicos
    (id, dat_movimentacao, parc_id, past_id, status, dat_status, fase, dat_fase, unif_id, exercicio,
     titr_id, num_lancamento, num_parcela, dat_lancamento, vlr_lancamento, tot_parcelas, dat_vencimento,
     vlr_parcela, vlr_pagamento, incluido_por, incluido_em, alterado_por, alterado_em, acordo_lanc_id,
     rppi_id, vlr_parcela_original, incide_selic, lanc_id, acordo_numero, anotacoes, cda_numero, cda_ano,
     livro, cda_principal, cda_correcao, cda_multa, cda_juros, jud_numero, jud_ano, jud_comarca, jud_foro,
     jud_vara, jud_tj_numero, jud_dat_judicial, jud_dat_tribunal_justica, jud_principal, jud_correcao,
     jud_multa, jud_juros, sta_cota_unica, cod_arrecadador, cod_convenio, identificacao_bancaria,
     cod_agencia, cod_cedente, bdam_numero, observacoes, data_arquivo_baixa, data_pagto, data_credito,
     seq_registro_baixa, lote_baixa, num_folha_cda, fund_legal, num_proc_adm_cda, ano_proc_adm_cda,
     num_proc_adm_jud, ano_proc_adm_jud, pix_img_qr_cod, pix_qr_cod_base64, pix_link_location)
  SELECT nextval('sirf_financeiro.s_rf_parcela_historicos'), sirf_financeiro.agora(), p_parc_id,
         rp.past_id, rp.status, rp.dat_status, rp.fase, rp.dat_fase, rp.unif_id, rp.exercicio,
         rp.titr_id, rp.num_lancamento, rp.num_parcela, rp.dat_lancamento, rp.vlr_lancamento,
         rp.tot_parcelas, rp.dat_vencimento, rp.vlr_parcela, rp.vlr_pagamento, rp.incluido_por,
         rp.incluido_em, rp.alterado_por, rp.alterado_em, rp.acordo_lanc_id, rp.rppi_id,
         rp.vlr_parcela_original, rp.incide_selic, rp.lanc_id, rp.acordo_numero, p_anotacoes,
         rp.cda_numero, rp.cda_ano, rp.livro, rp.cda_principal, rp.cda_correcao, rp.cda_multa,
         rp.cda_juros, rp.jud_numero, rp.jud_ano, rp.jud_comarca, rp.jud_foro, rp.jud_vara,
         rp.jud_tj_numero, rp.jud_dat_judicial, rp.jud_dat_tribunal_justica, rp.jud_principal,
         rp.jud_correcao, rp.jud_multa, rp.jud_juros, rp.sta_cota_unica, rp.cod_arrecadador,
         rp.cod_convenio, rp.identificacao_bancaria, rp.cod_agencia, rp.cod_cedente, rp.bdam_numero,
         p_observacoes, rp.data_arquivo_baixa, rp.data_pagto, rp.data_credito, rp.seq_registro_baixa,
         rp.lote_baixa, rp.num_folha_cda, rp.fund_legal, rp.num_proc_adm_cda, rp.ano_proc_adm_cda,
         rp.num_proc_adm_jud, rp.ano_proc_adm_jud, rp.pix_img_qr_cod, rp.pix_qr_cod_base64,
         rp.pix_link_location
    FROM sirf_financeiro.rf_parcelas rp
   WHERE rp.id = p_parc_id
  RETURNING id INTO v_pahi_id;

  IF v_pahi_id IS NOT NULL THEN
    INSERT INTO sirf_financeiro.rf_parcela_composicao_hist
      (id, rubr_id, valor, parc_id, fase, valor_original, tipo_vinculo, pahi_id)
    SELECT nextval('sirf_financeiro.s_rf_parcela_composicao_hist'), rr.rubr_id, rr.valor, rr.parc_id,
           rr.fase, rr.valor_original, rr.tipo_vinculo, v_pahi_id
      FROM sirf_financeiro.rf_parcela_composicao rr
     WHERE rr.parc_id = p_parc_id;
    ok := true;
    p_pahi_id := v_pahi_id;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.calibra_parcela(
  p_parc_id numeric, p_valor_parcela numeric, p_valor_parcela_novo numeric,
  t_rubricas sirf_financeiro.row_rubrica[])
RETURNS void LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  rb                       sirf_financeiro.row_rubrica;
  v_total                  numeric;
  v_total_original         numeric;
  v_total_principal        numeric := 0;
  v_total_encargos         numeric := 0;
  v_vlr_novo_sem_encargos  numeric := 0;
BEGIN
  FOREACH rb IN ARRAY coalesce(t_rubricas, '{}') LOOP
    IF rb.tipo_vinculo = 'P' THEN
      v_total_principal := coalesce(v_total_principal, 0) + rb.valor;
    ELSE
      v_total_encargos := coalesce(v_total_encargos, 0) + rb.valor;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcela_composicao
                    WHERE parc_id = p_parc_id AND rubr_id = rb.rubr_id
                      AND fase = rb.fase AND tipo_vinculo = rb.tipo_vinculo) THEN
      INSERT INTO sirf_financeiro.rf_parcela_composicao
        (id, rubr_id, valor, valor_original, parc_id, fase, tipo_vinculo)
      VALUES (nextval('sirf_financeiro.s_rf_parcela_composicao'), rb.rubr_id, rb.valor, rb.valor,
              p_parc_id, rb.fase, rb.tipo_vinculo);
    END IF;
  END LOOP;

  SELECT coalesce(sum(valor), 0), coalesce(sum(valor_original), 0)
    INTO v_total, v_total_original
    FROM sirf_financeiro.rf_parcela_composicao
   WHERE parc_id = p_parc_id AND tipo_vinculo = 'P';

  IF v_total > 0 OR v_total_original > 0 THEN
    v_vlr_novo_sem_encargos := p_valor_parcela_novo - v_total_encargos;

    UPDATE sirf_financeiro.rf_parcela_composicao
       SET valor = round(v_vlr_novo_sem_encargos * CASE WHEN v_total > 0 THEN valor / v_total
                                                        ELSE valor_original / v_total_original END, 2)
     WHERE parc_id = p_parc_id AND tipo_vinculo = 'P';

    SELECT coalesce(sum(valor), 0), coalesce(sum(valor_original), 0)
      INTO v_total, v_total_original
      FROM sirf_financeiro.rf_parcela_composicao
     WHERE parc_id = p_parc_id AND tipo_vinculo = 'P';

    -- "and rownum = 1": a diferença de centavos vai para uma linha qualquer
    UPDATE sirf_financeiro.rf_parcela_composicao
       SET valor = valor + (v_vlr_novo_sem_encargos - v_total)
     WHERE ctid = (SELECT ctid FROM sirf_financeiro.rf_parcela_composicao
                    WHERE parc_id = p_parc_id AND tipo_vinculo = 'P' LIMIT 1);
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.ajusta_valor_parcela(p_parc_id numeric, p_valor_parcela_novo numeric)
RETURNS void LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_total numeric;
BEGIN
  SELECT sum(valor) INTO v_total FROM sirf_financeiro.rf_parcela_composicao WHERE parc_id = p_parc_id;

  IF v_total > 0 THEN
    UPDATE sirf_financeiro.rf_parcela_composicao
       SET valor          = round(p_valor_parcela_novo * (valor / v_total), 2),
           valor_original = round(p_valor_parcela_novo * (valor / v_total), 2)
     WHERE parc_id = p_parc_id;

    SELECT sum(valor) INTO v_total FROM sirf_financeiro.rf_parcela_composicao WHERE parc_id = p_parc_id;

    UPDATE sirf_financeiro.rf_parcela_composicao
       SET valor          = valor + (p_valor_parcela_novo - v_total),
           valor_original = valor + (p_valor_parcela_novo - v_total)
     WHERE ctid = (SELECT ctid FROM sirf_financeiro.rf_parcela_composicao WHERE parc_id = p_parc_id LIMIT 1);

    UPDATE sirf_financeiro.rf_parcelas
       SET vlr_parcela = p_valor_parcela_novo, vlr_parcela_original = p_valor_parcela_novo
     WHERE id = p_parc_id;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.calibra_lancamento(
  INOUT t_rubricas sirf_financeiro.row_rubrica[], p_total_parcelas numeric,
  OUT p_vlr_lancamento numeric, OUT p_vlr_parcela numeric, OUT p_dif_ajuste numeric)
LANGUAGE plpgsql AS $$
DECLARE
  v_vlr_lancamento_ori numeric := 0;
  v_rb                 sirf_financeiro.row_rubrica;
BEGIN
  FOR i IN 1 .. coalesce(array_length(t_rubricas, 1), 0) LOOP
    v_rb := t_rubricas[i];
    v_vlr_lancamento_ori := v_vlr_lancamento_ori + v_rb.valor;
    v_rb.valor := round(v_rb.valor / p_total_parcelas, 2);
    t_rubricas[i] := v_rb;
  END LOOP;

  p_vlr_parcela := 0;
  FOR i IN 1 .. coalesce(array_length(t_rubricas, 1), 0) LOOP
    p_vlr_parcela := p_vlr_parcela + t_rubricas[i].valor;
  END LOOP;
  p_vlr_lancamento := p_vlr_parcela * p_total_parcelas;
  p_dif_ajuste := v_vlr_lancamento_ori - p_vlr_lancamento;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.troca_rubrica(p_rubr_id numeric, p_fase text)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  rr       sirf_financeiro.rf_rubricas_det%ROWTYPE;
  v_codigo numeric;
BEGIN
  SELECT * INTO rr
    FROM sirf_financeiro.rf_rubricas_det
   WHERE rubr_id = p_rubr_id
     AND sirf_financeiro.agora() BETWEEN data_inicio AND coalesce(data_fim, sirf_financeiro.agora())
   LIMIT 1;
  IF FOUND THEN
    v_codigo := CASE p_fase WHEN 'N' THEN rr.codigo
                            WHEN 'D' THEN rr.codigo_divida
                            WHEN 'E' THEN rr.codigo_ajuizado END;
  END IF;
  IF v_codigo IS NULL THEN
    v_codigo := rr.codigo;
  END IF;
  RETURN v_codigo;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.existe_rubrica(
  t_rubricas sirf_financeiro.row_rubrica[], p_codigo numeric, p_tipo_vinculo text)
RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  FOR i IN 1 .. coalesce(array_length(t_rubricas, 1), 0) LOOP
    IF t_rubricas[i].codigo = p_codigo AND t_rubricas[i].tipo_vinculo = p_tipo_vinculo THEN
      RETURN i;
    END IF;
  END LOOP;
  RETURN 0;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.add_valor_rubrica(
  t_rubricas sirf_financeiro.row_rubrica[], p_rubr_id numeric, p_valor numeric,
  p_fase text, p_tipo_vinculo text)
RETURNS sirf_financeiro.row_rubrica[] LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_codigo numeric;
  v_index  integer;
  v_rb     sirf_financeiro.row_rubrica;
BEGIN
  t_rubricas := coalesce(t_rubricas, '{}');
  IF p_valor > 0 THEN
    v_codigo := sirf_financeiro.troca_rubrica(p_rubr_id, p_fase);
    v_index  := sirf_financeiro.existe_rubrica(t_rubricas, v_codigo, p_tipo_vinculo);
    IF v_index = 0 THEN
      t_rubricas := t_rubricas || ROW(p_rubr_id, v_codigo, NULL, p_valor, p_fase, p_tipo_vinculo)::sirf_financeiro.row_rubrica;
    ELSE
      v_rb := t_rubricas[v_index];
      v_rb.codigo := v_codigo;
      v_rb.valor  := v_rb.valor + p_valor;
      v_rb.fase   := p_fase;
      t_rubricas[v_index] := v_rb;
    END IF;
  END IF;
  RETURN t_rubricas;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.reserva_numeracao(
  p_identificacao text, p_ctrl1 numeric, p_ctrl2 numeric, p_ctrl3 numeric, p_ctrl4 numeric)
RETURNS numeric LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_sequencia numeric := 0;
  v_ctrl1 numeric := coalesce(p_ctrl1, 0);
  v_ctrl2 numeric := coalesce(p_ctrl2, 0);
  v_ctrl3 numeric := coalesce(p_ctrl3, 0);
  v_ctrl4 numeric := coalesce(p_ctrl4, 0);
BEGIN
  SELECT coalesce(sequencia, 0) + 1 INTO v_sequencia
    FROM sirf_financeiro.rf_controle_numeracoes
   WHERE identificacao = p_identificacao
     AND ctrl1 = coalesce(p_ctrl1, ctrl1)
     AND ctrl2 = coalesce(p_ctrl2, ctrl2)
     AND ctrl3 = coalesce(p_ctrl3, ctrl3)
     AND ctrl4 = coalesce(p_ctrl4, ctrl4)
   LIMIT 1
   FOR UPDATE;

  IF NOT FOUND THEN
    v_sequencia := 1;
    INSERT INTO sirf_financeiro.rf_controle_numeracoes (identificacao, ctrl1, ctrl2, ctrl3, ctrl4, sequencia)
    VALUES (p_identificacao, v_ctrl1, v_ctrl2, v_ctrl3, v_ctrl4, v_sequencia);
  ELSE
    UPDATE sirf_financeiro.rf_controle_numeracoes
       SET sequencia = v_sequencia
     WHERE identificacao = p_identificacao
       AND ctrl1 = v_ctrl1 AND ctrl2 = v_ctrl2 AND ctrl3 = v_ctrl3 AND ctrl4 = v_ctrl4;
  END IF;
  RETURN v_sequencia;
END;
$$;

-- -----------------------------------------------------------------------------
-- Atraso, inflação e descontos
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_meses_atraso(p_dat_base timestamp, p_dat_vencto timestamp)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_meses         numeric := 0;
  v_adiciona_mes  numeric;
  v_considera_dia numeric;
  t_parametros    jsonb := sirf_financeiro.carrega_parametros();
BEGIN
  v_adiciona_mes  := sirf_financeiro.par(t_parametros, 'ADICIONA_MES_JUROS_APOS_DIA_VENCIDO');
  v_considera_dia := sirf_financeiro.par(t_parametros, 'CONSIDERA_DIA_PARA_COBRAR_JUROS');

  IF p_dat_vencto <= p_dat_base AND v_considera_dia = 1 THEN
    v_meses := trunc(sirf_financeiro.months_between(p_dat_base, p_dat_vencto));
  ELSIF p_dat_vencto <= p_dat_base THEN
    v_meses := (extract(year FROM p_dat_base) - extract(year FROM p_dat_vencto)) * 12
             + (extract(month FROM p_dat_base) - extract(month FROM p_dat_vencto));
  END IF;

  IF v_adiciona_mes = 1 AND p_dat_base > p_dat_vencto THEN
    v_meses := v_meses + 1;
  END IF;
  RETURN v_meses;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_atrasado(
  p_dat_vencto timestamp, p_dat_base timestamp, OUT qtd_dias_atraso numeric, OUT atrasado boolean)
LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  v_qtd_dias_atraso numeric;
  v_qtd_dias_fds    numeric := 0;
  v_qtd_feriados    numeric := 0;
  v_data_ref        timestamp;
BEGIN
  qtd_dias_atraso := 0;
  IF p_dat_vencto >= p_dat_base THEN
    atrasado := false;
  ELSE
    v_data_ref := p_dat_vencto;                       -- SAC 1039872/2024
    FOR i IN 1 .. (p_dat_base::date - p_dat_vencto::date) LOOP
      IF extract(dow FROM v_data_ref) IN (0, 6) THEN  -- to_char(d,'D') in ('1','7'): domingo e sábado
        v_qtd_dias_fds := coalesce(v_qtd_dias_fds, 0) + 1;
      END IF;
      v_data_ref := v_data_ref + interval '1 day';
    END LOOP;

    SELECT count(*) INTO v_qtd_feriados
      FROM sirf_financeiro.rf_dias_nao_uteis
     WHERE dia_nao_util BETWEEN p_dat_vencto AND p_dat_base;

    v_qtd_dias_atraso := trunc(sirf_financeiro.dias(p_dat_base, p_dat_vencto));

    IF (v_qtd_dias_atraso - (v_qtd_dias_fds + v_qtd_feriados)) > 0 THEN
      qtd_dias_atraso := v_qtd_dias_atraso;
      atrasado := true;
    ELSE
      atrasado := false;
    END IF;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_indice_inflacao(
  p_dat_base timestamp, p_dat_lancamento timestamp,
  p_incide_selic text DEFAULT 'N', p_tipo_inflacao numeric DEFAULT 1)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  v_a numeric;
  v_l numeric;
  v_indice numeric;
BEGIN
  IF p_incide_selic = 'N' THEN
    SELECT indice INTO v_a FROM sirf_financeiro.rf_indice_correcao
     WHERE p_dat_base BETWEEN dat_inicio AND coalesce(dat_final, p_dat_base)
       AND tipo_inflacao = p_tipo_inflacao
     LIMIT 1;
    IF NOT FOUND THEN v_a := 1; END IF;

    SELECT indice INTO v_l FROM sirf_financeiro.rf_indice_correcao
     WHERE p_dat_lancamento BETWEEN dat_inicio AND coalesce(dat_final, p_dat_lancamento)
       AND tipo_inflacao = p_tipo_inflacao
     LIMIT 1;
    IF NOT FOUND THEN v_l := 1; END IF;

    v_indice := v_a / v_l;
  ELSE
    SELECT 1 + ((coalesce(sum(valor), 0) / 100) + .01) INTO v_indice
      FROM sirf_financeiro.rf_indice_selic
     WHERE to_char(dia_referencia, 'YYYYMM') > to_char(p_dat_lancamento, 'YYYYMM')
       AND dia_referencia < p_dat_base;
  END IF;
  RETURN v_indice;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.busca_desconto(
  p_parc_id numeric, p_dat_base timestamp,
  OUT p_principal numeric, OUT p_correcao numeric, OUT p_multa numeric,
  OUT p_juros numeric, OUT p_honorarios numeric, OUT p_despesas numeric)
LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  i record;
BEGIN
  p_principal := 1; p_correcao := 1; p_multa := 1; p_juros := 1; p_honorarios := 1; p_despesas := 1;
  FOR i IN SELECT aplicacao_em, (1 - (desconto / 100)) AS desconto
             FROM sirf_financeiro.rf_parcela_desconto
            WHERE parc_id = p_parc_id
              AND p_dat_base >= dat_inicio
              AND p_dat_base <= coalesce(dat_final, p_dat_base) LOOP
    IF i.aplicacao_em = 'P' THEN p_principal  := i.desconto; END IF;
    IF i.aplicacao_em = 'C' THEN p_correcao   := i.desconto; END IF;
    IF i.aplicacao_em = 'M' THEN p_multa      := i.desconto; END IF;
    IF i.aplicacao_em = 'J' THEN p_juros      := i.desconto; END IF;
    IF i.aplicacao_em = 'H' THEN p_honorarios := i.desconto; END IF;
    IF i.aplicacao_em = 'D' THEN p_despesas   := i.desconto; END IF;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.busca_desconto_abat(
  p_parc_id numeric, p_dat_base timestamp,
  OUT p_principal numeric, OUT p_correcao numeric, OUT p_multa numeric,
  OUT p_juros numeric, OUT p_honorarios numeric, OUT p_despesas numeric)
LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  i record;
BEGIN
  p_principal := 0; p_correcao := 0; p_multa := 0; p_juros := 0; p_honorarios := 0; p_despesas := 0;
  FOR i IN SELECT aplicacao_em, sum(valor) AS valor
             FROM sirf_financeiro.rf_parcela_abatimentos
            WHERE parc_id = p_parc_id
            GROUP BY aplicacao_em LOOP
    IF i.aplicacao_em = 'P' THEN p_principal  := i.valor; END IF;
    IF i.aplicacao_em = 'C' THEN p_correcao   := i.valor; END IF;
    IF i.aplicacao_em = 'M' THEN p_multa      := i.valor; END IF;
    IF i.aplicacao_em = 'J' THEN p_juros      := i.valor; END IF;
    IF i.aplicacao_em = 'H' THEN p_honorarios := i.valor; END IF;
    IF i.aplicacao_em = 'D' THEN p_despesas   := i.valor; END IF;
  END LOOP;
END;
$$;

-- -----------------------------------------------------------------------------
-- CALCULA_ENCARGOS: o coração do financeiro (correção, multa, juros, honorários)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.calcula_encargos(
  p_parc_id numeric, p_titr_id numeric, p_dat_lancamento timestamp, p_dat_vencto timestamp,
  p_fase text, p_incide_selic text, p_dat_base timestamp, p_adere_ppi text, p_num_parcelas_ppi numeric,
  OUT p_rppi_id numeric, OUT p_valor numeric, OUT p_valor_corrigido numeric, OUT p_correcao numeric,
  OUT p_multa numeric, OUT p_juros numeric, OUT p_honorarios numeric, OUT p_custas numeric,
  OUT t_rubricas sirf_financeiro.row_rubrica[],
  t_parametros jsonb DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  e CURSOR (p_encargo text, p_dias numeric) FOR
    SELECT * FROM sirf_financeiro.rf_encargos
     WHERE titr_id = p_titr_id AND fase = p_fase AND tipo_encargo = p_encargo
       AND p_dat_vencto BETWEEN dat_inicio_vigencia AND coalesce(dat_final_vigencia, p_dat_vencto)
       AND p_dias BETWEEN p1 AND p2;
  -- TROCA DA MULTA E JUROS
  e2 CURSOR (p_encargo text, p_dias numeric, p_troca_ano numeric) FOR
    SELECT * FROM sirf_financeiro.rf_encargos
     WHERE titr_id = p_titr_id AND fase = p_fase AND tipo_encargo = p_encargo
       AND p_troca_ano::text = to_char(dat_final_vigencia, 'YYYY')
       AND p_dias BETWEEN p1 AND p2;

  r_e     sirf_financeiro.rf_encargos%ROWTYPE;
  v_found boolean;
  rppi    record;
  v_ppi_found boolean := false;
  rparc   record;
  i       record;

  v_inflacao               numeric;
  v_tipo_tributo           text;
  v_vlr_original           numeric := 0;
  v_vlr_corrigido          numeric := 0;
  v_vlr_correcao           numeric := 0;
  v_vlr_multa              numeric := 0;
  v_vlr_juros              numeric := 0;
  v_vlr_honorarios         numeric := 0;

  v_desc_principal numeric; v_desc_correcao numeric; v_desc_multa numeric;
  v_desc_juros numeric; v_desc_honorarios numeric; v_desc_despesas numeric;
  v_desc_principal_ab numeric; v_desc_correcao_ab numeric; v_desc_multa_ab numeric;
  v_desc_juros_ab numeric; v_desc_honorarios_ab numeric; v_desc_despesas_ab numeric;

  v_meses_atraso       numeric := 0;
  v_dias_atraso        numeric := 0;
  v_per_juros_aplicar  numeric := 0;
  v_per_multa_aplicar  numeric := 0;

  v_existe_ppi             boolean := false;
  v_vencimento_mes         numeric;
  v_vlr_original_sem_ppi   numeric := 0;
  v_vlr_corrigido_sem_ppi  numeric := 0;
  v_vlr_correcao_sem_ppi   numeric := 0;
  v_vlr_multa_sem_ppi      numeric := 0;
  v_vlr_juros_sem_ppi      numeric := 0;
  v_aplica_30              numeric;
  v_data_base_lanc         timestamp;
  v_data_base_calc         timestamp;
  v_tipo_inflacao          numeric;
  v_corr_acumulada         text := 'N';
  v_ind_correcao           numeric;
  v_ano_lancamento         numeric;
  v_troca_multa_ano        numeric;
  v_troca_juros_ano        numeric;
  v_atrasado               boolean;
  v_exercicio_base         timestamp;
  v_data_lancamento        timestamp;
  v_ajuste_anual           text;
  v_ajuste_anual_lancto    numeric;
  v_ajuste_diario          text;
  v_num_acordo             numeric;
  v_num_parcela            numeric;
  v_juros_sobre_multa      text;
  v_tmp1 text; v_tmp2 text;
  v_base_multa             numeric;
  v_base_juros             numeric;
BEGIN
  t_parametros := coalesce(t_parametros, sirf_financeiro.carrega_parametros());
  v_juros_sobre_multa := sirf_financeiro.par(t_parametros, 'JUROS_SOBRE_MULTA')::text;
  t_rubricas := '{}';

  v_meses_atraso := sirf_financeiro.fnc_meses_atraso(p_dat_base, p_dat_vencto);

  SELECT tipo_tributo, correcao_acumulada INTO v_tmp1, v_tmp2
    FROM sirf_financeiro.rf_tipo_tributo WHERE id = p_titr_id;
  IF FOUND THEN                          -- Oracle: FETCH sem linha não mexe nas variáveis
    v_tipo_tributo := v_tmp1;
    v_corr_acumulada := v_tmp2;
  END IF;

  SELECT parc.*, round(sirf_financeiro.months_between(sirf_financeiro.agora(), dat_lancamento), 0) AS meses_efetivacao
    INTO rparc
    FROM sirf_financeiro.rf_parcelas parc WHERE id = p_parc_id;

  SELECT d.*, p.dat_limite_origem INTO rppi
    FROM sirf_financeiro.rf_ppi p, sirf_financeiro.rf_ppi_detalhes d
   WHERE p_dat_base BETWEEN p.dat_ini_vigencia AND coalesce(p.dat_fim_vigencia, p_dat_base)
     AND p_num_parcelas_ppi BETWEEN d.parcela_ini AND d.parcela_fim
     AND d.rppi_id = p.id
   LIMIT 1;
  IF FOUND THEN
    v_ppi_found := true;
    IF p_adere_ppi = 'S' THEN
      v_existe_ppi := true;
      p_rppi_id := rppi.rppi_id;
    END IF;
  END IF;

  SELECT * INTO v_desc_principal, v_desc_correcao, v_desc_multa, v_desc_juros, v_desc_honorarios, v_desc_despesas
    FROM sirf_financeiro.busca_desconto(p_parc_id, p_dat_base);
  SELECT * INTO v_desc_principal_ab, v_desc_correcao_ab, v_desc_multa_ab, v_desc_juros_ab, v_desc_honorarios_ab, v_desc_despesas_ab
    FROM sirf_financeiro.busca_desconto_abat(p_parc_id, p_dat_base);

  FOR i IN SELECT * FROM sirf_financeiro.rf_parcela_composicao
            WHERE parc_id = p_parc_id AND tipo_vinculo = 'P' LOOP
    IF NOT v_existe_ppi THEN
      t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, i.rubr_id,
                      sirf_financeiro.arredonda(i.valor * v_desc_principal), i.fase, i.tipo_vinculo);
    ELSIF v_existe_ppi AND v_tipo_tributo = 'T' THEN
      t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, i.rubr_id,
                      sirf_financeiro.arredonda(i.valor * v_desc_principal * (1 - (rppi.des_trib_principal / 100))),
                      i.fase, i.tipo_vinculo);
    ELSIF v_existe_ppi AND v_tipo_tributo = 'N' THEN
      t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, i.rubr_id,
                      sirf_financeiro.arredonda(i.valor * v_desc_principal * (1 - (rppi.des_ntrib_principal / 100))),
                      i.fase, i.tipo_vinculo);
    END IF;
  END LOOP;

  IF coalesce(array_length(t_rubricas, 1), 0) = 0 THEN
    p_valor := 0; p_valor_corrigido := 0; p_correcao := 0; p_multa := 0; p_juros := 0; p_honorarios := 0;
    RETURN;
  END IF;

  v_vlr_original := 0;
  FOR k IN 1 .. array_length(t_rubricas, 1) LOOP
    v_vlr_original := v_vlr_original + t_rubricas[k].valor;
  END LOOP;

  SELECT tipo_inflacao, acordo_numero, num_parcela
    INTO STRICT v_tipo_inflacao, v_num_acordo, v_num_parcela
    FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;

  v_ajuste_anual_lancto := sirf_financeiro.par(t_parametros, 'AJUSTE_ANUAL_POR_INDICE_LANCAMENTO');
  v_vencimento_mes      := sirf_financeiro.par(t_parametros, 'CORRECAO_VENCIMENTO');

  IF v_vencimento_mes = 1 AND NOT coalesce(p_incide_selic = 'S' AND v_num_acordo IS NOT NULL, false) THEN
    -- parcelamento do Simples Nacional corrige pela Selic do lançamento até o mês anterior ao vencimento
    v_data_base_lanc := p_dat_vencto;
  ELSE
    v_data_base_lanc := p_dat_lancamento;
  END IF;

  v_aplica_30 := sirf_financeiro.par(t_parametros, 'APLICACAO_30_DIAS');
  SELECT qtd_dias_atraso, atrasado INTO v_dias_atraso, v_atrasado
    FROM sirf_financeiro.fnc_atrasado(p_dat_vencto, p_dat_base);

  IF v_aplica_30 = 1 THEN
    IF mod(v_dias_atraso, 30) = 0 THEN
      v_data_base_calc := p_dat_base;
    ELSE
      -- janeiro não volta para o mês anterior (usaria o índice do ano anterior)
      v_data_base_calc := CASE WHEN extract(month FROM p_dat_base) = 1 THEN p_dat_base
                               ELSE sirf_financeiro.add_months(p_dat_base, -1) END;
    END IF;
  ELSE
    v_data_base_calc := p_dat_base;
  END IF;

  IF v_corr_acumulada = 'N' THEN
    v_inflacao := sirf_financeiro.fnc_indice_inflacao(v_data_base_calc, v_data_base_lanc, p_incide_selic, v_tipo_inflacao);
  END IF;

  -- ---------------------------------------------------------------- CORREÇÃO
  r_e := NULL;
  OPEN e('C', v_dias_atraso);
  FETCH e INTO r_e;
  v_found := FOUND;
  v_ajuste_anual  := r_e.ajuste_anual;
  v_ajuste_diario := r_e.ajuste_diario;

  IF v_found THEN
    IF v_atrasado OR coalesce(r_e.ajuste_anual, 'N') = 'S'
       OR coalesce(p_incide_selic = 'S' AND v_num_acordo IS NOT NULL, false) THEN

      IF coalesce(r_e.ajuste_anual, 'N') = 'S' AND p_incide_selic = 'N' AND coalesce(r_e.ajuste_diario, 'N') = 'N' THEN
        -- Ano base do índice para tributos com correção anual:
        -- E = exercício do lançamento, V = 1º vencimento, L = 1 ano após efetivar, D = data do lançamento
        v_exercicio_base := make_date(extract(year FROM sirf_financeiro.agora())::int, 1, 1);
        IF coalesce(r_e.tip_ajuste_anual, 'E') = 'E' THEN
          v_data_lancamento := make_date(rparc.exercicio::int, 1, 1);
        ELSIF coalesce(r_e.tip_ajuste_anual, 'E') = 'V' THEN
          SELECT date_trunc('month', min(dat_vencimento)) INTO v_data_lancamento
            FROM sirf_financeiro.rf_parcelas
           WHERE (exercicio, titr_id, num_lancamento) = (SELECT exercicio, titr_id, num_lancamento
                                                           FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id);
        ELSIF coalesce(r_e.tip_ajuste_anual, 'E') = 'L' AND rparc.meses_efetivacao >= 12 THEN
          v_data_lancamento := date_trunc('month', rparc.dat_lancamento);
          v_exercicio_base  := make_date(extract(year FROM sirf_financeiro.agora())::int,
                                         extract(month FROM sirf_financeiro.add_months(rparc.dat_lancamento, -1))::int, 1);
        ELSIF coalesce(r_e.tip_ajuste_anual, 'E') = 'D' THEN
          v_data_lancamento := date_trunc('day', rparc.dat_lancamento);
        ELSE
          v_data_lancamento := make_date(extract(year FROM sirf_financeiro.agora())::int, 1, 1);
        END IF;

        IF coalesce(v_ajuste_anual_lancto::text, '0') = '1' THEN
          v_inflacao := sirf_financeiro.fnc_indice_inflacao(p_dat_base, p_dat_lancamento, p_incide_selic, v_tipo_inflacao);
        ELSE
          v_inflacao := sirf_financeiro.fnc_indice_inflacao(v_exercicio_base, v_data_lancamento, p_incide_selic, v_tipo_inflacao);
        END IF;

      ELSIF p_incide_selic = 'S' AND v_num_acordo IS NOT NULL AND coalesce(r_e.ajuste_diario, 'N') = 'N' THEN
        IF v_num_parcela = 1 THEN
          v_inflacao := 1.0;
        ELSIF v_num_parcela = 2 THEN
          v_inflacao := 1.01;
        ELSE
          v_inflacao := sirf_financeiro.fnc_indice_inflacao(p_dat_vencto, v_data_base_lanc, p_incide_selic, v_tipo_inflacao);
        END IF;
      ELSIF r_e.ajuste_anual = 'D' THEN
        v_inflacao := sirf_financeiro.fnc_indice_inflacao(p_dat_base, p_dat_lancamento, p_incide_selic, v_tipo_inflacao);
      ELSIF coalesce(r_e.ajuste_diario, 'N') = 'S' THEN
        v_inflacao := p_dat_base::date - p_dat_vencto::date;
      END IF;

      IF v_corr_acumulada = 'N' THEN
        v_vlr_correcao := sirf_financeiro.arredonda(((v_vlr_original * v_inflacao) - v_vlr_original) * v_desc_correcao);
        v_vlr_correcao := sirf_financeiro.fnc_valor_abatimento(v_vlr_correcao, v_desc_correcao_ab);
      ELSIF v_corr_acumulada = 'S' THEN          -- correção acumulando sobre o principal
        v_vlr_correcao := v_vlr_original;
        FOR v_ind_correcao IN SELECT indice FROM sirf_financeiro.rf_indice_correcao
                               WHERE tipo_inflacao = v_tipo_inflacao AND dat_inicio >= p_dat_vencto
                               ORDER BY dat_inicio LOOP
          v_vlr_correcao := v_vlr_correcao + sirf_financeiro.arredonda((v_vlr_correcao * v_ind_correcao) / 100);
        END LOOP;
        v_vlr_correcao := v_vlr_correcao - v_vlr_original;
      END IF;

      v_vlr_correcao_sem_ppi := v_vlr_correcao;

      IF v_existe_ppi AND v_tipo_tributo = 'T' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
        v_vlr_correcao := v_vlr_correcao * (1 - (rppi.des_trib_correcao / 100));
      ELSIF v_existe_ppi AND v_tipo_tributo = 'N' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
        v_vlr_correcao := v_vlr_correcao * (1 - (rppi.des_ntrib_correcao / 100));
      END IF;

      v_vlr_corrigido := sirf_financeiro.arredonda(v_vlr_correcao + v_vlr_original);
      t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, r_e.rubr_id, v_vlr_correcao, p_fase, 'C');
    END IF;
  ELSE
    v_vlr_correcao := 0;
    v_vlr_corrigido := v_vlr_original;
  END IF;
  CLOSE e;

  -- ---------------------------------------------------------------- MULTA E JUROS
  IF v_atrasado THEN
    v_troca_multa_ano := sirf_financeiro.par(t_parametros, 'TROCA_MULTA_ANO');
    IF v_troca_multa_ano IS NOT NULL THEN
      SELECT exercicio INTO STRICT v_ano_lancamento FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
    END IF;

    r_e := NULL;
    IF v_troca_multa_ano IS NOT NULL AND v_ano_lancamento = v_troca_multa_ano
       AND extract(year FROM p_dat_vencto) > v_troca_multa_ano THEN
      OPEN e2('M', v_dias_atraso, v_troca_multa_ano);
      FETCH e2 INTO r_e;
      v_found := FOUND;
      CLOSE e2;
    ELSE
      OPEN e('M', v_dias_atraso);
      FETCH e INTO r_e;
      v_found := FOUND;
      CLOSE e;
    END IF;

    IF v_found THEN
      v_base_multa := CASE p_incide_selic WHEN 'S' THEN v_vlr_original
                           ELSE CASE WHEN coalesce(r_e.calc_sobre_vlr_corrigido, 'S') = 'S' THEN v_vlr_corrigido
                                     ELSE v_vlr_original END END;
      IF coalesce(r_e.percentual_limite, 0) > 0 THEN
        v_per_multa_aplicar := v_dias_atraso * r_e.percentual;
        IF v_per_multa_aplicar > r_e.percentual_limite THEN
          v_per_multa_aplicar := r_e.percentual_limite / 100;
        ELSE
          v_per_multa_aplicar := v_per_multa_aplicar / 100;
        END IF;
        v_vlr_multa := v_base_multa * v_per_multa_aplicar;
      ELSE
        v_vlr_multa := v_base_multa * (r_e.percentual / 100);
      END IF;
      v_vlr_multa := sirf_financeiro.fnc_valor_abatimento(v_vlr_multa, v_desc_multa_ab);
      v_vlr_multa := sirf_financeiro.arredonda(v_vlr_multa);
      v_vlr_multa_sem_ppi := v_vlr_multa;

      IF v_existe_ppi AND v_tipo_tributo = 'T' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
        v_vlr_multa := v_vlr_multa * (1 - (rppi.des_trib_multa / 100));
      ELSIF v_existe_ppi AND v_tipo_tributo = 'N' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
        v_vlr_multa := v_vlr_multa * (1 - (rppi.des_ntrib_multa / 100));
      END IF;
      v_vlr_multa := sirf_financeiro.arredonda(v_vlr_multa * v_desc_multa);
      t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, r_e.rubr_id, v_vlr_multa, p_fase, 'M');
    ELSE
      v_vlr_multa := 0;
    END IF;

    v_troca_juros_ano := sirf_financeiro.par(t_parametros, 'TROCA_JUROS_ANO');
    IF v_troca_juros_ano IS NOT NULL THEN
      SELECT exercicio INTO STRICT v_ano_lancamento FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
    END IF;

    r_e := NULL;
    IF v_troca_juros_ano IS NOT NULL AND v_ano_lancamento = v_troca_juros_ano
       AND extract(year FROM p_dat_vencto) > v_troca_juros_ano THEN
      -- BUG ORACLE: a troca de JUROS procura o encargo pelo ano da troca de MULTA (v_troca_multa_ano)
      OPEN e2('J', v_dias_atraso, v_troca_multa_ano);
      FETCH e2 INTO r_e;
      v_found := FOUND;
      CLOSE e2;
    ELSE
      OPEN e('J', v_dias_atraso);
      FETCH e INTO r_e;
      v_found := FOUND;
      CLOSE e;
    END IF;

    IF v_found THEN
      v_base_juros := CASE p_incide_selic WHEN 'S' THEN v_vlr_original
                           ELSE CASE WHEN coalesce(r_e.calc_sobre_vlr_corrigido, 'S') = 'S' THEN v_vlr_corrigido
                                     ELSE v_vlr_original END END
                    + CASE WHEN v_juros_sobre_multa = '1' THEN coalesce(v_vlr_multa, 0) ELSE 0 END;
      IF coalesce(r_e.percentual_limite, 0) > 0 THEN
        v_per_juros_aplicar := v_dias_atraso * r_e.percentual;
        IF v_per_juros_aplicar > r_e.percentual_limite THEN
          v_per_juros_aplicar := r_e.percentual_limite / 100;
        ELSE
          v_per_juros_aplicar := v_per_juros_aplicar / 100;
        END IF;
        v_vlr_juros := v_base_juros * v_per_juros_aplicar;
      ELSE
        v_vlr_juros := v_base_juros * (v_meses_atraso * (r_e.percentual / 100));
      END IF;
      v_vlr_juros := sirf_financeiro.fnc_valor_abatimento(v_vlr_juros, v_desc_juros_ab);
      v_vlr_juros := sirf_financeiro.arredonda(v_vlr_juros);
      v_vlr_juros_sem_ppi := v_vlr_juros;

      IF v_existe_ppi AND v_tipo_tributo = 'T' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
        v_vlr_juros := v_vlr_juros * (1 - (rppi.des_trib_juros / 100));
      ELSIF v_existe_ppi AND v_tipo_tributo = 'N' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
        v_vlr_juros := v_vlr_juros * (1 - (rppi.des_ntrib_juros / 100));
      END IF;
      v_vlr_juros := sirf_financeiro.arredonda(v_vlr_juros * v_desc_juros);
      t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, r_e.rubr_id, v_vlr_juros, p_fase, 'J');
    ELSE
      v_vlr_juros := 0;
    END IF;
  ELSE
    v_vlr_multa := 0;
    v_vlr_juros := 0;
  END IF;

  -- ---------------------------------------------------------------- HONORÁRIOS
  r_e := NULL;
  OPEN e('H', v_dias_atraso);
  FETCH e INTO r_e;
  v_found := FOUND;
  CLOSE e;
  IF v_found THEN
    -- Oracle avalia o parâmetro só quando há PPI (curto-circuito do AND)
    IF v_existe_ppi AND sirf_financeiro.par(t_parametros, 'HONORARIO_SEM_DESC_PPI') = 1 THEN
      -- BUG ORACLE: v_vlr_corrigido_sem_ppi e v_vlr_original_sem_ppi nunca recebem valor (ficam 0):
      -- o honorário "sem desconto do PPI" sai só sobre multa + juros
      IF coalesce(r_e.calc_sobre_vlr_corrigido, 'S') = 'S' THEN
        v_vlr_honorarios := sirf_financeiro.arredonda((v_vlr_corrigido_sem_ppi + v_vlr_multa_sem_ppi + v_vlr_juros_sem_ppi) * (r_e.percentual / 100));
      ELSE
        v_vlr_honorarios := sirf_financeiro.arredonda((v_vlr_original_sem_ppi + v_vlr_multa_sem_ppi + v_vlr_juros_sem_ppi) * (r_e.percentual / 100));
      END IF;
    ELSE
      IF coalesce(r_e.calc_sobre_vlr_corrigido, 'S') = 'S' THEN
        v_vlr_honorarios := sirf_financeiro.arredonda((v_vlr_corrigido + v_vlr_multa + v_vlr_juros) * (r_e.percentual / 100));
      ELSE
        v_vlr_honorarios := sirf_financeiro.arredonda((v_vlr_original + v_vlr_multa + v_vlr_juros) * (r_e.percentual / 100));
      END IF;
    END IF;
    IF v_existe_ppi AND v_tipo_tributo = 'T' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
      v_vlr_honorarios := v_vlr_honorarios * (1 - (rppi.des_trib_honorarios / 100));
    ELSIF v_existe_ppi AND v_tipo_tributo = 'N' AND p_dat_vencto <= coalesce(rppi.dat_limite_origem, p_dat_vencto) THEN
      v_vlr_honorarios := v_vlr_honorarios * (1 - (rppi.des_ntrib_honorarios / 100));
    END IF;
    v_vlr_honorarios := sirf_financeiro.fnc_valor_abatimento(v_vlr_honorarios, v_desc_honorarios_ab);
    v_vlr_honorarios := sirf_financeiro.arredonda(v_vlr_honorarios * v_desc_honorarios);
    t_rubricas := sirf_financeiro.add_valor_rubrica(t_rubricas, r_e.rubr_id, v_vlr_honorarios, p_fase, 'H');
  ELSE
    v_vlr_honorarios := 0;
  END IF;

  p_valor           := v_vlr_original;
  p_valor_corrigido := v_vlr_corrigido;
  p_correcao        := v_vlr_correcao;
  p_multa           := v_vlr_multa;
  p_juros           := v_vlr_juros;
  p_honorarios      := v_vlr_honorarios;

  IF (coalesce(v_ajuste_anual, 'N') = 'S' AND p_incide_selic = 'N' AND p_titr_id <> 31)
     OR coalesce(v_ajuste_diario, 'N') = 'S' THEN
    p_valor := v_vlr_corrigido;
    p_correcao := 0;
  ELSIF p_incide_selic = 'S' AND v_num_acordo IS NULL THEN
    p_correcao := 0;
    p_juros := v_vlr_juros + v_vlr_correcao;
    p_valor_corrigido := p_valor;
  END IF;
  -- p_custas nunca recebe valor no Oracle (sai NULL)
END;
$$;
-- =============================================================================
-- Consultas de débitos e lançamentos (as funções PIPELINED do Oracle)
-- =============================================================================

CREATE OR REPLACE FUNCTION sirf_financeiro.debitos(
  p_unif_id numeric, p_dat_base timestamp DEFAULT sirf_financeiro.agora(),
  p_parc_id numeric DEFAULT NULL, p_adere_ppi text DEFAULT 'N', p_num_parcelas_ppi numeric DEFAULT 0)
RETURNS SETOF sirf_financeiro.row_parcela LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  l                   sirf_financeiro.rf_parcelas%ROWTYPE;
  p_row               sirf_financeiro.row_parcela;
  v_sta_visualiza_app text;
  v_participa_acordo  text;
  v_participa_do_acordo_numero numeric;
  v_rppi_id           numeric;
  t_rubricas          sirf_financeiro.row_rubrica[];
  t_parametros        jsonb := sirf_financeiro.carrega_parametros();
  v_cod numeric; v_des text; v_vis text;
BEGIN
  FOR l IN
    WITH lancamentos AS (
      SELECT p.* FROM sirf_financeiro.rf_parcelas p
       WHERE p.unif_id = p_unif_id
         AND p.id = coalesce(p_parc_id, p.id)
         AND p.titr_id != 41
         AND p.acordo_numero IS NULL
         AND p.status IN ('A', 'S')
         AND ((p.sta_cota_unica = 'S' AND dat_vencimento >= date_trunc('day', p_dat_base))
              OR (p.sta_cota_unica = 'N'))),
    parcelamentos AS (
      SELECT p.* FROM sirf_financeiro.rf_parcelas p, lancamentos l
       WHERE p.status IN ('A', 'S') AND p.lanc_id = l.acordo_lanc_id),
    agregacoes AS (
      SELECT pp.* FROM sirf_financeiro.rf_parcelas pp, parcelamentos p
       WHERE p.status IN ('A', 'S') AND pp.lanc_id = p.acordo_lanc_id)
    SELECT * FROM lancamentos
    UNION SELECT * FROM parcelamentos
    UNION SELECT * FROM agregacoes
  LOOP
    SELECT codigo, descricao, sta_visualiza_app INTO v_cod, v_des, v_vis
      FROM sirf_financeiro.rf_tipo_tributo WHERE id = l.titr_id;
    IF FOUND THEN
      p_row.codigo_tributo := v_cod; p_row.des_tributo := v_des; v_sta_visualiza_app := v_vis;
    ELSE
      p_row.codigo_tributo := NULL; p_row.des_tributo := NULL; v_sta_visualiza_app := 'S';
    END IF;

    SELECT sum(valor) INTO p_row.tot_abatimento
      FROM sirf_financeiro.rf_parcela_abatimentos WHERE parc_id = l.id;

    SELECT descricao INTO p_row.situacao FROM sirf_financeiro.rf_parcela_status WHERE id = l.past_id;

    IF l.acordo_lanc_id IS NOT NULL THEN
      SELECT acordo_numero INTO v_participa_do_acordo_numero
        FROM sirf_financeiro.rf_parcelas
       WHERE lanc_id = l.acordo_lanc_id AND acordo_numero IS NOT NULL
       LIMIT 1;
      IF NOT FOUND THEN
        v_participa_acordo := 'N';
        v_participa_do_acordo_numero := NULL;
      ELSIF v_participa_do_acordo_numero IS NOT NULL THEN
        v_participa_acordo := 'S';
      END IF;
    ELSE
      v_participa_acordo := 'N';
      v_participa_do_acordo_numero := NULL;
    END IF;

    IF v_sta_visualiza_app = 'S' THEN
      p_row.id := l.id;
      p_row.unif_id := p_unif_id;   -- (não l.unif_id: parcelamento de várias inscrições)
      p_row.past_id := l.past_id;
      p_row.status := l.status;
      p_row.dat_status := l.dat_status;
      p_row.fase := l.fase;
      p_row.des_fase := CASE l.fase WHEN 'N' THEN 'Normal' WHEN 'D' THEN 'Divida Ativa' WHEN 'E' THEN 'Execucao' END;
      p_row.dat_fase := l.dat_fase;
      p_row.exercicio := l.exercicio;
      p_row.titr_id := l.titr_id;
      p_row.num_lancamento := l.num_lancamento;
      p_row.num_parcela := l.num_parcela;
      p_row.identificacao_bancaria := l.identificacao_bancaria;
      p_row.dat_lancamento := l.dat_lancamento;
      p_row.vlr_lancamento := l.vlr_lancamento;
      p_row.tot_parcelas := l.tot_parcelas;
      p_row.dat_vencimento := l.dat_vencimento;
      p_row.vlr_parcela := l.vlr_parcela;
      p_row.vlr_pagamento := l.vlr_pagamento;
      p_row.vlr_corrigido := 0; p_row.vlr_correcao := 0; p_row.vlr_multa := 0;
      p_row.vlr_juros := 0; p_row.vlr_honorarios := 0;
      p_row.acordo_numero := l.acordo_numero;
      p_row.acordo_lanc_id := CASE WHEN l.acordo_numero IS NOT NULL THEN l.lanc_id
                                   WHEN v_participa_acordo = 'S' THEN l.acordo_lanc_id END;
      p_row.cda_ano := l.cda_ano; p_row.cda_numero := l.cda_numero; p_row.livro := l.livro;
      p_row.cda_principal := l.cda_principal; p_row.cda_correcao := l.cda_correcao;
      p_row.cda_multa := l.cda_multa; p_row.cda_juros := l.cda_juros;
      p_row.cda_dat_inscricao := l.cda_dat_inscricao;
      p_row.jud_numero := l.jud_numero; p_row.jud_ano := l.jud_ano; p_row.jud_comarca := l.jud_comarca;
      p_row.jud_foro := l.jud_foro; p_row.jud_vara := l.jud_vara; p_row.jud_tj_numero := l.jud_tj_numero;
      p_row.jud_dat_judicial := l.jud_dat_judicial; p_row.jud_dat_tribunal_justica := l.jud_dat_tribunal_justica;
      p_row.participa_acordo := v_participa_acordo;
      p_row.participa_do_acordo_numero := v_participa_do_acordo_numero;
      p_row.sta_cota_unica := l.sta_cota_unica;
      p_row.lanc_id := l.lanc_id;

      SELECT c.p_rppi_id, c.p_valor, c.p_valor_corrigido, c.p_correcao, c.p_multa, c.p_juros,
             c.p_honorarios, c.p_custas, c.t_rubricas
        INTO v_rppi_id, p_row.vlr_parcela, p_row.vlr_corrigido, p_row.vlr_correcao, p_row.vlr_multa,
             p_row.vlr_juros, p_row.vlr_honorarios, p_row.vlr_custas, t_rubricas
        FROM sirf_financeiro.calcula_encargos(p_row.id, p_row.titr_id, p_row.dat_lancamento, p_row.dat_vencimento,
                                              p_row.fase, l.incide_selic, p_dat_base, p_adere_ppi,
                                              p_num_parcelas_ppi, t_parametros) c;

      p_row.vlr_total := p_row.vlr_parcela + p_row.vlr_correcao + p_row.vlr_multa + p_row.vlr_juros + p_row.vlr_honorarios;
      RETURN NEXT p_row;
    END IF;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.lancamentos(p_unif_id numeric, p_parc_id numeric DEFAULT NULL)
RETURNS SETOF sirf_financeiro.row_parcela LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  l                   sirf_financeiro.rf_parcelas%ROWTYPE;
  p_row               sirf_financeiro.row_parcela;
  v_sta_visualiza_app text;
  v_participa_acordo  text;
  v_participa_do_acordo_numero numeric;
  v_cod numeric; v_des text; v_vis text;
BEGIN
  FOR l IN
    SELECT * FROM sirf_financeiro.rf_parcelas p
     WHERE p.unif_id = p_unif_id AND p.id = coalesce(p_parc_id, p.id)
       AND p.titr_id != 41 AND p.acordo_numero IS NULL AND p.sta_cota_unica = 'N'
    UNION
    SELECT * FROM sirf_financeiro.rf_parcelas pp      -- parcelamentos de outras inscrições
     WHERE pp.lanc_id IN (SELECT DISTINCT acordo_lanc_id FROM sirf_financeiro.rf_parcelas p
                           WHERE p.unif_id = p_unif_id AND p.id = coalesce(p_parc_id, p.id)
                             AND p.sta_cota_unica = 'N')
    UNION
    SELECT * FROM sirf_financeiro.rf_parcelas ppp     -- agregações desses parcelamentos
     WHERE ppp.lanc_id IN (SELECT acordo_lanc_id FROM sirf_financeiro.rf_parcelas pp
                            WHERE pp.lanc_id IN (SELECT DISTINCT acordo_lanc_id FROM sirf_financeiro.rf_parcelas p
                                                  WHERE p.unif_id = p_unif_id AND p.id = coalesce(p_parc_id, p.id)
                                                    AND p.sta_cota_unica = 'N'))
  LOOP
    SELECT codigo, descricao, sta_visualiza_app INTO v_cod, v_des, v_vis
      FROM sirf_financeiro.rf_tipo_tributo WHERE id = l.titr_id;
    IF FOUND THEN
      p_row.codigo_tributo := v_cod; p_row.des_tributo := v_des; v_sta_visualiza_app := v_vis;
    ELSE
      p_row.codigo_tributo := NULL; p_row.des_tributo := NULL; v_sta_visualiza_app := 'S';
    END IF;

    SELECT descricao INTO p_row.situacao FROM sirf_financeiro.rf_parcela_status WHERE id = l.past_id;

    IF l.acordo_lanc_id IS NOT NULL THEN
      SELECT acordo_numero INTO v_participa_do_acordo_numero
        FROM sirf_financeiro.rf_parcelas
       WHERE lanc_id = l.acordo_lanc_id AND acordo_numero IS NOT NULL LIMIT 1;
      IF NOT FOUND THEN
        v_participa_acordo := 'N';
        v_participa_do_acordo_numero := NULL;
      ELSIF v_participa_do_acordo_numero IS NOT NULL THEN
        v_participa_acordo := 'S';
      END IF;
    ELSE
      v_participa_acordo := 'N';
      v_participa_do_acordo_numero := NULL;
    END IF;

    IF v_sta_visualiza_app = 'S' THEN
      p_row.id := l.id; p_row.unif_id := p_unif_id; p_row.past_id := l.past_id; p_row.status := l.status;
      p_row.dat_status := l.dat_status; p_row.fase := l.fase;
      p_row.des_fase := CASE l.fase WHEN 'N' THEN 'Normal' WHEN 'D' THEN 'Divida Ativa' WHEN 'E' THEN 'Execucao' END;
      p_row.dat_fase := l.dat_fase; p_row.exercicio := l.exercicio; p_row.titr_id := l.titr_id;
      p_row.num_lancamento := l.num_lancamento; p_row.num_parcela := l.num_parcela;
      p_row.identificacao_bancaria := l.identificacao_bancaria; p_row.dat_lancamento := l.dat_lancamento;
      p_row.vlr_lancamento := l.vlr_lancamento; p_row.tot_parcelas := l.tot_parcelas;
      p_row.dat_vencimento := l.dat_vencimento; p_row.vlr_parcela := l.vlr_parcela;
      p_row.vlr_pagamento := l.vlr_pagamento;
      p_row.acordo_numero := l.acordo_numero;
      p_row.acordo_lanc_id := CASE WHEN l.acordo_numero IS NOT NULL THEN l.lanc_id ELSE l.acordo_lanc_id END;
      p_row.cda_ano := l.cda_ano; p_row.cda_numero := l.cda_numero; p_row.livro := l.livro;
      p_row.cda_principal := l.cda_principal; p_row.cda_correcao := l.cda_correcao;
      p_row.cda_multa := l.cda_multa; p_row.cda_juros := l.cda_juros;
      p_row.cda_dat_inscricao := l.cda_dat_inscricao;
      p_row.jud_numero := l.jud_numero; p_row.jud_ano := l.jud_ano; p_row.jud_comarca := l.jud_comarca;
      p_row.jud_foro := l.jud_foro; p_row.jud_vara := l.jud_vara; p_row.jud_tj_numero := l.jud_tj_numero;
      p_row.jud_dat_judicial := l.jud_dat_judicial; p_row.jud_dat_tribunal_justica := l.jud_dat_tribunal_justica;
      p_row.participa_acordo := v_participa_acordo;
      p_row.participa_do_acordo_numero := v_participa_do_acordo_numero;
      p_row.sta_cota_unica := l.sta_cota_unica; p_row.lanc_id := l.lanc_id;
      p_row.vlr_corrigido := 0;
      p_row.vlr_total := 0; p_row.vlr_correcao := 0; p_row.vlr_multa := 0;
      p_row.vlr_juros := 0; p_row.vlr_honorarios := 0;
      RETURN NEXT p_row;
    END IF;
  END LOOP;
END;
$$;

-- =============================================================================
-- Lançamento e parcelamento
-- =============================================================================
CREATE OR REPLACE FUNCTION sirf_financeiro.adiciona_lancamento(
  p_unif_id numeric, p_codigo_tributo numeric, p_incide_selic text, p_fase text, p_rppi_id numeric,
  p_dat_lancamento timestamp, p_dat_ini_vencimento timestamp, p_total_parcelas numeric,
  p_total_parcelas_honor numeric, p_vlr_parcela numeric, p_vlr_lancamento numeric, p_vlr_entrada numeric,
  p_acordo boolean, p_gera_numero_acordo boolean,
  p_desconto_cota_unica_1 numeric, p_desconto_cota_unica_2 numeric, p_desconto_cota_unica_3 numeric,
  p_vencto_cota_unica_1 timestamp, p_vencto_cota_unica_2 timestamp, p_vencto_cota_unica_3 timestamp,
  t_origens numeric[], INOUT t_rubricas sirf_financeiro.row_rubrica[],
  OUT p_lanc_id numeric, OUT p_acordo_numero numeric, INOUT p_exercicio numeric,
  OUT p_num_lancamento numeric, OUT p_msg_erro text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_titr_id         numeric;
  v_exercicio       numeric;
  v_num_lancamento  numeric;
  v_acordo_numero   numeric;
  v_lanc_id         numeric;
  v_parc_id         numeric;
  v_vlr_tot_rubricas numeric := 0;
  v_cod_arrecadador numeric := 0;
  v_cod_convenio    numeric := 0;
  v_cod_agencia     numeric := 0;
  v_cod_cedente     numeric := 0;
  v_tipo_inflacao   numeric := 1;
  v_vlr_honorarios  numeric := 0;
  v_vlr_parcela_sem_honorarios numeric := 0;
  v_vlr_parcela     numeric := 0;
  t_rub_cu          sirf_financeiro.row_rubrica[];
  v_rb              sirf_financeiro.row_rubrica;
  v_hist            record;
  v_desc            numeric[];
  v_venc            timestamp[];
  v_tt              record;
  v_n               integer := coalesce(array_length(t_rubricas, 1), 0);
BEGIN
  t_rubricas := coalesce(t_rubricas, '{}');
  BEGIN
    IF p_codigo_tributo IS NULL THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Codigo do Tributo é obrigatorio.');
    ELSE
      SELECT id, cod_arrecadador, cod_convenio, cod_agencia, cod_cedente, tipo_inflacao INTO v_tt
        FROM sirf_financeiro.rf_tipo_tributo WHERE codigo = p_codigo_tributo;
      IF NOT FOUND THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Codigo de tributo nao existe.');
      ELSE
        v_titr_id := v_tt.id; v_cod_arrecadador := v_tt.cod_arrecadador; v_cod_convenio := v_tt.cod_convenio;
        v_cod_agencia := v_tt.cod_agencia; v_cod_cedente := v_tt.cod_cedente; v_tipo_inflacao := v_tt.tipo_inflacao;
        IF v_cod_arrecadador <= 0 THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Tributo nao esta configurado com codigo do arrecadador/Banco.');
        END IF;
        IF v_cod_convenio <= 0 THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Tributo nao esta configurado com codigo do convenio.');
        END IF;
      END IF;
    END IF;

    IF p_total_parcelas_honor > p_total_parcelas THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Honorarios só podem ser parcelados até o numero maximo de parcelas do parcelamento.');
    END IF;
    IF p_total_parcelas_honor < 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Obrigatorio informar o numero de parcelas p honorarios, senao souber informe o numero de parcelas do parcelamento.');
    END IF;
    IF coalesce(p_total_parcelas, 0) <= 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Numero de parcelas deve ser maior que 0.');
    END IF;
    IF coalesce(p_vlr_parcela, 0) <= 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Valor da parcela deve ser maior que 0.');
    END IF;

    IF p_acordo AND t_origens IS NULL THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O parametro ACORDO esta como VERDADEIRO, mas as origens nao foram passadas.');
    ELSIF p_acordo AND coalesce(array_length(t_origens, 1), 0) <= 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O parametro ACORDO esta como VERDADEIRO, mas as origens nao foram passadas.');
    END IF;
    IF t_origens IS NOT NULL AND NOT p_acordo AND coalesce(array_length(t_origens, 1), 0) > 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O parametro ACORDO esta como FALSO, mas foram passadas origens.');
    END IF;

    IF v_n <= 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'É obrigatorio enviar as rubricas que compoe o lancamento.');
    ELSE
      FOR i IN 1 .. v_n LOOP
        v_vlr_tot_rubricas := v_vlr_tot_rubricas + t_rubricas[i].valor;
        IF t_rubricas[i].tipo_vinculo = 'H' THEN
          v_vlr_honorarios := v_vlr_honorarios + round(t_rubricas[i].valor / p_total_parcelas_honor, 2);
        ELSE
          v_vlr_parcela_sem_honorarios := v_vlr_parcela_sem_honorarios + round(t_rubricas[i].valor / p_total_parcelas, 2);
        END IF;
      END LOOP;

      IF p_vlr_lancamento != v_vlr_tot_rubricas THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, concat('A soma do total das rubricas deve ser igual ao valor do lancamento. Rubricas - ',
                                                                  v_vlr_tot_rubricas, ' Lancamento - ', p_vlr_lancamento));
      END IF;
      IF p_vlr_entrada > v_vlr_tot_rubricas THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O valor de entrada nao pode ser maior que o valor da divida.');
      END IF;
      IF p_vlr_entrada > 0 AND p_total_parcelas_honor != p_total_parcelas THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao pode ser considerado o valor de entrada quando esta sendo feito o parcelamento de honorarios diferente do numero de parcelas do acordo.');
      END IF;
    END IF;

    IF p_msg_erro IS NULL THEN
      v_exercicio := coalesce(p_exercicio, extract(year FROM p_dat_lancamento));
      v_num_lancamento := sirf_financeiro.reserva_numeracao('LANCAMENTO', v_exercicio, v_titr_id, NULL, NULL);
      IF p_acordo AND p_gera_numero_acordo THEN
        v_acordo_numero := sirf_financeiro.reserva_numeracao('ACORDO', NULL, NULL, NULL, NULL);
      END IF;

      v_lanc_id := nextval('sirf_financeiro.s_rf_parcelas_lanc');

      FOR i IN 1 .. p_total_parcelas::int LOOP
        IF i <= p_total_parcelas_honor THEN
          v_vlr_parcela := v_vlr_parcela_sem_honorarios + v_vlr_honorarios;
        ELSE
          v_vlr_parcela := v_vlr_parcela_sem_honorarios;
        END IF;

        IF p_vlr_entrada > 0 THEN
          v_vlr_parcela := ((v_vlr_parcela * p_total_parcelas) - p_vlr_entrada) / (p_total_parcelas - 1);
          v_vlr_parcela := sirf_financeiro.arredonda(v_vlr_parcela);
        END IF;

        INSERT INTO sirf_financeiro.rf_parcelas
          (id, unif_id, past_id, status, dat_status, fase, dat_fase, exercicio, titr_id, num_lancamento,
           num_parcela, cod_arrecadador, cod_convenio, identificacao_bancaria, dat_lancamento, vlr_lancamento,
           tot_parcelas, dat_vencimento, vlr_parcela, vlr_pagamento, incluido_por, incluido_em, alterado_por,
           alterado_em, acordo_lanc_id, rppi_id, vlr_parcela_original, incide_selic, lanc_id, acordo_numero,
           cod_agencia, cod_cedente, tipo_inflacao)
        VALUES
          (nextval('sirf_financeiro.s_rf_parcelas'), p_unif_id, 'A', 'A', sirf_financeiro.agora(), p_fase,
           sirf_financeiro.agora(), v_exercicio, v_titr_id, v_num_lancamento, i, v_cod_arrecadador, v_cod_convenio,
           sirf_financeiro.reserva_numeracao('IDBANCARIA', v_cod_arrecadador, v_cod_convenio, NULL, NULL),
           p_dat_lancamento, p_vlr_lancamento, p_total_parcelas, sirf_financeiro.add_months(p_dat_ini_vencimento, i - 1),
           v_vlr_parcela, 0, sirf_financeiro.usuario_atual(), sirf_financeiro.agora(), NULL, NULL, NULL, p_rppi_id,
           v_vlr_parcela, p_incide_selic, v_lanc_id, v_acordo_numero, v_cod_agencia, v_cod_cedente, v_tipo_inflacao)
        RETURNING id INTO v_parc_id;

        FOR j IN 1 .. v_n LOOP
          v_rb := t_rubricas[j];
          IF v_rb.tipo_vinculo != 'H' THEN
            INSERT INTO sirf_financeiro.rf_parcela_composicao (id, rubr_id, valor, valor_original, parc_id, fase, tipo_vinculo)
            VALUES (nextval('sirf_financeiro.s_rf_parcela_composicao'), v_rb.rubr_id, round(v_rb.valor / p_total_parcelas, 2),
                    round(v_rb.valor / p_total_parcelas, 2), v_parc_id, v_rb.fase, 'P');
          END IF;
          IF v_rb.tipo_vinculo = 'H' AND i <= p_total_parcelas_honor THEN
            INSERT INTO sirf_financeiro.rf_parcela_composicao (id, rubr_id, valor, valor_original, parc_id, fase, tipo_vinculo)
            VALUES (nextval('sirf_financeiro.s_rf_parcela_composicao'), v_rb.rubr_id, v_vlr_honorarios, v_vlr_honorarios,
                    v_parc_id, v_rb.fase, 'P');
          END IF;
        END LOOP;

        IF i = 1 AND p_vlr_entrada > 0 THEN
          PERFORM sirf_financeiro.ajusta_valor_parcela(v_parc_id, p_vlr_entrada);
        ELSE
          PERFORM sirf_financeiro.ajusta_valor_parcela(v_parc_id, v_vlr_parcela);
        END IF;

        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(v_parc_id, 'Inicio do lancamento.', NULL);
        IF NOT v_hist.ok THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
        END IF;
      END LOOP;

      -- Cotas únicas 1, 2 e 3 (no Oracle eram três blocos iguais: parcela 997, 998 e 999)
      v_desc := ARRAY[p_desconto_cota_unica_1, p_desconto_cota_unica_2, p_desconto_cota_unica_3];
      v_venc := ARRAY[p_vencto_cota_unica_1, p_vencto_cota_unica_2, p_vencto_cota_unica_3];
      FOR k IN 1 .. 3 LOOP
        IF v_desc[k] > 0 THEN
          t_rub_cu := t_rubricas;
          v_vlr_tot_rubricas := 0;
          FOR i IN 1 .. coalesce(array_length(t_rub_cu, 1), 0) LOOP
            v_rb := t_rub_cu[i];
            v_rb.valor := round(v_rb.valor * (1 - (v_desc[k] / 100)), 2);
            t_rub_cu[i] := v_rb;
            v_vlr_tot_rubricas := v_vlr_tot_rubricas + v_rb.valor;
          END LOOP;

          INSERT INTO sirf_financeiro.rf_parcelas
            (id, unif_id, past_id, status, dat_status, fase, dat_fase, exercicio, titr_id, num_lancamento,
             num_parcela, cod_arrecadador, cod_convenio, identificacao_bancaria, dat_lancamento, vlr_lancamento,
             tot_parcelas, dat_vencimento, vlr_parcela, vlr_pagamento, incluido_por, incluido_em, alterado_por,
             alterado_em, acordo_lanc_id, rppi_id, vlr_parcela_original, incide_selic, lanc_id, acordo_numero,
             sta_cota_unica, tipo_inflacao, cod_agencia, cod_cedente)
          VALUES
            (nextval('sirf_financeiro.s_rf_parcelas'), p_unif_id, 'A', 'A', sirf_financeiro.agora(), 'N',
             sirf_financeiro.agora(), v_exercicio, v_titr_id, v_num_lancamento, 996 + k, v_cod_arrecadador,
             v_cod_convenio, sirf_financeiro.reserva_numeracao('IDBANCARIA', v_cod_arrecadador, v_cod_convenio, NULL, NULL),
             p_dat_lancamento, p_vlr_parcela * p_total_parcelas, p_total_parcelas, v_venc[k], v_vlr_tot_rubricas, 0,
             sirf_financeiro.usuario_atual(), sirf_financeiro.agora(), NULL, NULL, NULL, p_rppi_id, v_vlr_tot_rubricas,
             p_incide_selic, v_lanc_id, v_acordo_numero, 'S', v_tipo_inflacao, v_cod_agencia, v_cod_cedente)
          RETURNING id INTO v_parc_id;

          FOR j IN 1 .. coalesce(array_length(t_rub_cu, 1), 0) LOOP
            v_rb := t_rub_cu[j];
            INSERT INTO sirf_financeiro.rf_parcela_composicao (id, rubr_id, valor, valor_original, parc_id, fase, tipo_vinculo)
            VALUES (nextval('sirf_financeiro.s_rf_parcela_composicao'), v_rb.rubr_id, v_rb.valor, v_rb.valor,
                    v_parc_id, v_rb.fase, v_rb.tipo_vinculo);
          END LOOP;
          SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(v_parc_id, 'Inicio do lancamento cota unica.', NULL);
          IF NOT v_hist.ok THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
          END IF;
        END IF;
      END LOOP;

      IF t_origens IS NOT NULL AND coalesce(array_length(t_origens, 1), 0) > 0 AND p_msg_erro IS NULL THEN
        FOR k IN 1 .. array_length(t_origens, 1) LOOP
          UPDATE sirf_financeiro.rf_parcelas
             SET acordo_lanc_id = v_lanc_id, alterado_por = sirf_financeiro.usuario_atual(),
                 alterado_em = sirf_financeiro.agora(), vlr_parcela_original = vlr_parcela
           WHERE id = t_origens[k];
          SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(t_origens[k],
                   concat('Esta parcela foi inclusa no acordo[', v_lanc_id, ']'), NULL);
          IF NOT v_hist.ok THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
          END IF;
        END LOOP;
      END IF;
    END IF;

    p_lanc_id := v_lanc_id;
    p_acordo_numero := v_acordo_numero;
    p_exercicio := v_exercicio;
    p_num_lancamento := v_num_lancamento;

    IF p_msg_erro IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';            -- = ROLLBACK do Oracle
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
  ok := p_msg_erro IS NULL;
END;
$$;

-- PARCELAMENTO e PARCELAMENTO_SBS têm o mesmo esqueleto; a diferença está marcada
CREATE OR REPLACE FUNCTION sirf_financeiro._parcelamento(
  p_sbs boolean, p_unif_id numeric, p_parc_ids text, p_dat_base timestamp, p_num_parcelas numeric,
  p_num_parcelas_honor numeric, p_vlr_entrada numeric, p_adere_ppi text, p_tipo_pessoa text,
  p_gera_numero_acordo boolean, p_dat_vencimento timestamp, p_tip_tributo numeric,
  p_vlr_custas numeric, p_rubr_id_custas numeric,
  OUT p_acordo_numero numeric, OUT p_acordo_lanc_id numeric, OUT p_msg_erro text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  rp                 sirf_financeiro.rf_parcelas%ROWTYPE;
  rppi               sirf_financeiro.rf_ppi%ROWTYPE;
  t_rubricas         sirf_financeiro.row_rubrica[];
  t_rub_parc         sirf_financeiro.row_rubrica[] := '{}';
  v_vlr_lancamento   numeric := 0;
  v_vlr_parcela      numeric;
  v_rppi_id          numeric;
  v_rppi_id_aderido  numeric;
  v_fase             text;
  v_incide_selic     text;
  v_parc_ids         text;
  a_parcelas         text[];
  t_origens          numeric[] := '{}';
  t_parametros       jsonb;
  v_codigo           numeric;
  v_fator            numeric;
  v_lanc             record;
  v_parc_id_1        numeric;
BEGIN
  t_parametros := sirf_financeiro.carrega_parametros();
  BEGIN
    v_parc_ids := nullif(p_parc_ids, '');
    IF substr(v_parc_ids, length(v_parc_ids), 1) = ',' THEN
      v_parc_ids := nullif(substr(v_parc_ids, 1, length(v_parc_ids) - 1), '');
    END IF;
    a_parcelas := string_to_array(v_parc_ids, ',');   -- APEX_UTIL.STRING_TO_TABLE

    IF v_parc_ids IS NOT NULL THEN
      FOR i IN 1 .. coalesce(array_length(a_parcelas, 1), 0) LOOP
        t_origens := t_origens || a_parcelas[i]::numeric;

        FOR rp IN SELECT p.* FROM sirf_financeiro.rf_parcelas p
                   WHERE id = a_parcelas[i]::numeric AND p.status = 'A' AND p.sta_cota_unica = 'N' LOOP
          IF rp.status = 'A' THEN
            v_vlr_parcela := rp.vlr_parcela;
            v_fase := 'N';

            SELECT c.p_rppi_id, c.p_valor, c.t_rubricas INTO v_rppi_id, v_vlr_parcela, t_rubricas
              FROM sirf_financeiro.calcula_encargos(rp.id, rp.titr_id, rp.dat_lancamento, rp.dat_vencimento, rp.fase,
                                                    rp.incide_selic, p_dat_base, p_adere_ppi, p_num_parcelas,
                                                    t_parametros) c;

            IF p_sbs THEN
              v_fator := coalesce(sirf_financeiro.par(t_parametros, 'ACUMULAR_PERCENTUAL_PARCELAMENTO'), 0);
              IF v_fator > 0 THEN
                v_fator := (p_num_parcelas * (p_num_parcelas - 1)) * (0.5 * v_fator) / 100;
                v_fator := (v_fator * v_vlr_parcela) / p_num_parcelas;
                v_vlr_parcela := v_vlr_parcela + v_fator;
              END IF;
            END IF;

            IF v_rppi_id IS NOT NULL THEN
              v_rppi_id_aderido := v_rppi_id;
            END IF;

            IF coalesce(array_length(t_rubricas, 1), 0) > 0 THEN
              FOR j IN 1 .. array_length(t_rubricas, 1) LOOP
                IF p_sbs THEN
                  t_rub_parc := sirf_financeiro.add_valor_rubrica(t_rub_parc, t_rubricas[j].rubr_id, t_rubricas[j].valor,
                                                                   t_rubricas[j].fase, t_rubricas[j].tipo_vinculo);
                ELSE
                  -- BUG ORACLE? passa o CÓDIGO trocado no lugar do rubr_id (e troca de novo dentro do add)
                  v_codigo := sirf_financeiro.troca_rubrica(t_rubricas[j].rubr_id, t_rubricas[j].fase);
                  t_rub_parc := sirf_financeiro.add_valor_rubrica(t_rub_parc, v_codigo, t_rubricas[j].valor,
                                                                   t_rubricas[j].fase, t_rubricas[j].tipo_vinculo);
                END IF;
                v_vlr_lancamento := v_vlr_lancamento + t_rubricas[j].valor;
              END LOOP;
            ELSE
              p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao retornou as rubricas de composicao da parcela.');
            END IF;
          ELSIF rp.status = 'C' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcelamento interrompido pois foi selecionada uma parcela cancelada.');
          ELSIF rp.status = 'P' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcelamento interrompido pois foi selecionada uma parcela paga.');
          ELSIF rp.status = 'S' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcelamento interrompido pois foi selecionada uma parcela suspensa.');
          END IF;
        END LOOP;
      END LOOP;

      IF v_rppi_id_aderido IS NOT NULL THEN
        SELECT * INTO rppi FROM sirf_financeiro.rf_ppi WHERE id = v_rppi_id_aderido;
        v_incide_selic := CASE WHEN FOUND THEN coalesce(rppi.incide_selic, 'N') ELSE 'N' END;
      ELSE
        v_incide_selic := 'N';
      END IF;

      IF coalesce(array_length(t_rub_parc, 1), 0) > 0 THEN
        IF v_rppi_id_aderido IS NOT NULL THEN
          IF NOT (p_num_parcelas BETWEEN 1 AND rppi.numero_max_parcelas) THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'A quantidade de parcelas excede a quantidade permitida no PPI.');
          END IF;
          IF (v_vlr_lancamento / p_num_parcelas) < rppi.vlr_min_pf AND p_tipo_pessoa = 'F' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O valor da parcela é menor que o valor permitido no PPI para pessoa FISICA.');
          END IF;
          IF (v_vlr_lancamento / p_num_parcelas) < rppi.vlr_min_pj AND p_tipo_pessoa = 'J' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O valor da parcela é menor que o valor permitido no PPI para pessoa JURIDICA.');
          END IF;
        END IF;

        IF p_msg_erro IS NULL THEN
          IF NOT p_sbs THEN                          -- validação simples nacional
            v_incide_selic := CASE WHEN p_adere_ppi = 'S' THEN 'S' ELSE 'N' END;
          END IF;

          SELECT * INTO v_lanc
            FROM sirf_financeiro.adiciona_lancamento(
                   p_unif_id, CASE WHEN p_sbs THEN 41 ELSE coalesce(p_tip_tributo, 41) END,
                   v_incide_selic, v_fase, v_rppi_id_aderido, sirf_financeiro.agora(),
                   coalesce(p_dat_vencimento, sirf_financeiro.agora()), p_num_parcelas, p_num_parcelas_honor,
                   v_vlr_parcela, v_vlr_lancamento, p_vlr_entrada, true, p_gera_numero_acordo,
                   0, 0, 0, NULL, NULL, NULL, t_origens, t_rub_parc, NULL);
          IF NOT v_lanc.ok THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, v_lanc.p_msg_erro);
          ELSE
            p_acordo_numero := v_lanc.p_acordo_numero;
            p_acordo_lanc_id := v_lanc.p_lanc_id;

            IF p_sbs AND p_vlr_custas > 0 THEN
              SELECT id INTO STRICT v_parc_id_1 FROM sirf_financeiro.rf_parcelas
               WHERE exercicio = v_lanc.p_exercicio AND titr_id = 41
                 AND num_lancamento = v_lanc.p_num_lancamento AND num_parcela = 1;
              INSERT INTO sirf_financeiro.rf_parcela_composicao (id, rubr_id, valor, parc_id, fase, valor_original, tipo_vinculo)
              VALUES (nextval('sirf_financeiro.s_rf_parcela_composicao'), p_rubr_id_custas, p_vlr_custas, v_parc_id_1,
                      'N', v_vlr_parcela, 'P');
            END IF;
          END IF;
        END IF;
      END IF;
    ELSE
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foram selecionadas parcelas.');
    END IF;

    IF p_msg_erro IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
  ok := p_msg_erro IS NULL;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.parcelamento(
  p_unif_id numeric, p_parc_ids text, p_dat_base timestamp, p_num_parcelas numeric,
  p_num_parcelas_honor numeric, p_vlr_entrada numeric, p_adere_ppi text, p_tipo_pessoa text,
  p_gera_numero_acordo boolean,
  OUT p_acordo_numero numeric, OUT p_acordo_lanc_id numeric, OUT p_msg_erro text, OUT ok boolean,
  p_dat_vencimento timestamp DEFAULT NULL, p_tip_tributo numeric DEFAULT NULL)
LANGUAGE sql AS $$
  SELECT p_acordo_numero, p_acordo_lanc_id, p_msg_erro, ok
    FROM sirf_financeiro._parcelamento(false, p_unif_id, p_parc_ids, p_dat_base, p_num_parcelas,
           p_num_parcelas_honor, p_vlr_entrada, p_adere_ppi, p_tipo_pessoa, p_gera_numero_acordo,
           p_dat_vencimento, p_tip_tributo, 0, 0);
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.parcelamento_sbs(
  p_unif_id numeric, p_parc_ids text, p_dat_base timestamp, p_num_parcelas numeric,
  p_num_parcelas_honor numeric, p_vlr_entrada numeric, p_adere_ppi text, p_tipo_pessoa text,
  p_gera_numero_acordo boolean,
  OUT p_acordo_numero numeric, OUT p_acordo_lanc_id numeric, OUT p_msg_erro text, OUT ok boolean,
  p_dat_vencimento timestamp DEFAULT NULL, p_vlr_custas numeric DEFAULT 0, p_rubr_id_custas numeric DEFAULT 0)
LANGUAGE sql AS $$
  SELECT p_acordo_numero, p_acordo_lanc_id, p_msg_erro, ok
    FROM sirf_financeiro._parcelamento(true, p_unif_id, p_parc_ids, p_dat_base, p_num_parcelas,
           p_num_parcelas_honor, p_vlr_entrada, p_adere_ppi, p_tipo_pessoa, p_gera_numero_acordo,
           p_dat_vencimento, NULL, p_vlr_custas, p_rubr_id_custas);
$$;

-- =============================================================================
-- Cancelamento de parcela / acordo
-- =============================================================================
CREATE OR REPLACE FUNCTION sirf_financeiro.prc_calibra_lancamento_o(p_acord_lanc_id numeric)
RETURNS void LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  i record;
BEGIN
  FOR i IN SELECT parc.* FROM sirf_financeiro.rf_parcelas parc WHERE acordo_lanc_id = p_acord_lanc_id LOOP
    UPDATE sirf_financeiro.rf_parcelas SET vlr_parcela = vlr_parcela_original WHERE id = i.id;
    PERFORM sirf_financeiro.calibra_parcela(i.id, i.vlr_parcela_original, i.vlr_parcela_original, '{}');
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.calcula_abatimento_encargos(
  p_parc_id numeric, p_acor_lanc numeric, p_residual numeric, p_vlr_principal numeric,
  p_vlr_correcao numeric, p_vlr_multa numeric, p_vlr_juros numeric, p_vlr_honorario numeric,
  INOUT p_return text)
LANGUAGE plpgsql AS $$
DECLARE
  v_valores  numeric[] := ARRAY[p_vlr_correcao, p_vlr_multa, p_vlr_juros, p_vlr_honorario, p_vlr_principal];
  v_identif  text[]    := ARRAY['C', 'M', 'J', 'H', 'P'];
  v_residual numeric := p_residual;
  v_valor    numeric := 0;
  v_ctr      numeric := 1;
  v_idx      integer := 1;
BEGIN
  BEGIN
    WHILE v_ctr != 0 LOOP
      IF v_idx > 5 THEN   -- Oracle: ORA-06533 (subscript beyond count)
        RAISE EXCEPTION 'ORA-06533: Subscript beyond count';
      END IF;
      IF v_residual - v_valores[v_idx] <= 0 THEN
        v_ctr := 0;
        p_return := concat(p_return, ' ', v_identif[v_idx], ': ', v_valores[v_idx], ' - ', v_residual, ' -> ',
                           (v_valores[v_idx] - v_residual)::text);
        INSERT INTO sirf_financeiro.rf_parcela_abatimentos (parc_id, aplicacao_em, valor, acordo_lanc_id)
        VALUES (p_parc_id, v_identif[v_idx], v_residual, p_acor_lanc);
      ELSE
        p_return := concat(p_return, ' ', v_identif[v_idx], ': ', v_residual, ' - ', v_valores[v_idx], ' -> ',
                           (v_residual - v_valores[v_idx])::text);
        v_residual := v_residual - v_valores[v_idx];
        INSERT INTO sirf_financeiro.rf_parcela_abatimentos (parc_id, aplicacao_em, valor, acordo_lanc_id)
        VALUES (p_parc_id, v_identif[v_idx], v_valores[v_idx], p_acor_lanc);
        IF v_identif[v_idx] = 'P' THEN   -- calibra a parcela quando abate no principal
          v_valor := v_valores[v_idx] - v_residual;
          PERFORM sirf_financeiro.calibra_parcela(p_parc_id, v_valor, v_valor, '{}');
          p_return := concat(p_return, ' Calibrado o principal da parcela');
        END IF;
      END IF;
      v_idx := v_idx + 1;
    END LOOP;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION ' Erro % ', SQLERRM USING ERRCODE = 'P0001';
  END;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.cancelar(
  p_lanc_id numeric, p_parc_id numeric, p_past_id text,
  OUT p_msg_erro text, OUT ok boolean, p_observacoes text DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r                    sirf_financeiro.rf_parcelas%ROWTYPE;
  i                    record;
  pp                   record;
  v_hist               record;
  v_total_aberto       numeric;
  v_vlr_tot_pago       numeric;
  v_qtd_pagos          numeric;
  v_residual           numeric;
  v_infor              text;
  v_infor_abat         text;
  v_past_id            text;
  v_status             text;
  v_abat               numeric;
  v_total_parcelas_canceladas numeric := 0;
  v_is_parcelamento_ativo boolean;
  v_tipo_abatimento    numeric;
  t_parametros         jsonb;
BEGIN
  t_parametros := sirf_financeiro.carrega_parametros();
  v_tipo_abatimento := sirf_financeiro.par(t_parametros, 'TIPO_DE_ABATIMENTO_PARCELAMENTO');

  IF EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcela_status WHERE id = p_past_id AND status = 'C') THEN
    FOR r IN SELECT * FROM sirf_financeiro.rf_parcelas
              WHERE id = coalesce(p_parc_id, id) AND lanc_id = p_lanc_id LOOP

      v_is_parcelamento_ativo := EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcelas
                                          WHERE lanc_id = r.acordo_lanc_id AND acordo_numero IS NOT NULL);

      IF p_lanc_id IS NOT NULL AND p_parc_id IS NOT NULL AND r.acordo_numero IS NOT NULL THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao e possivel cancelar somente uma parcela de qualquer acordo, passe somente o numero de lancamento.');
        EXIT;
      END IF;

      IF p_past_id = 'PV' AND r.sta_cota_unica = 'N' THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao e possivel cancelar uma parcela que nao seja COTA UNICA com status de PV(Perda Validade).');
      END IF;

      IF p_msg_erro IS NULL THEN
        IF NOT v_is_parcelamento_ativo AND r.status = 'A' THEN
          UPDATE sirf_financeiro.rf_parcelas
             SET past_id = p_past_id, status = 'C', dat_status = sirf_financeiro.agora(),
                 alterado_por = sirf_financeiro.usuario_atual(), alterado_em = sirf_financeiro.agora()
           WHERE id = r.id;
          IF NOT FOUND THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcela nao foi encontrada.');
          ELSE
            SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, 'Parcela foi cancelada.', p_observacoes);
            IF NOT v_hist.ok THEN
              p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
            END IF;
            v_total_parcelas_canceladas := v_total_parcelas_canceladas + 1;

            SELECT count(*) INTO v_total_aberto FROM sirf_financeiro.rf_parcelas
             WHERE lanc_id = p_lanc_id AND status = 'A';

            IF v_total_aberto = 0 THEN
              -- Cancelamento e verificação de abatimento
              SELECT coalesce(sum(vlr_parcela_original), 0), count(*) INTO v_vlr_tot_pago, v_qtd_pagos
                FROM sirf_financeiro.rf_parcelas WHERE lanc_id = p_lanc_id AND status = 'P';
              v_residual := v_vlr_tot_pago;
              v_infor := concat(' Valor total Pago Parcelamento R$', v_residual);

              IF v_tipo_abatimento = 1 THEN
                DELETE FROM sirf_financeiro.rf_parcela_abatimentos WHERE acordo_lanc_id = r.lanc_id;
                PERFORM sirf_financeiro.prc_calibra_lancamento_o(r.lanc_id);
                FOR i IN
                  SELECT deb.titr_id, deb.dat_lancamento, deb.num_lancamento, deb.lanc_id, deb.exercicio,
                         sum(deb.vlr_parcela) principal, sum(deb.vlr_juros) juros, sum(deb.vlr_correcao) correcao,
                         sum(deb.vlr_multa) multa, sum(deb.vlr_total) total, trt.cod_classificacao
                    FROM sirf_financeiro.rf_parcelas parc
                    CROSS JOIN LATERAL sirf_financeiro.debitos(parc.unif_id, sirf_financeiro.agora()) deb
                    JOIN sirf_financeiro.rf_tipo_tributo trt ON trt.id = parc.titr_id
                   WHERE parc.acordo_lanc_id = r.lanc_id AND deb.id = parc.id
                   GROUP BY deb.titr_id, deb.dat_lancamento, deb.num_lancamento, deb.lanc_id, deb.exercicio, trt.cod_classificacao
                   ORDER BY trt.cod_classificacao, deb.dat_lancamento ASC, sum(deb.vlr_total) DESC
                LOOP
                  FOR pp IN
                    SELECT deb.* FROM sirf_financeiro.rf_parcelas parc
                      CROSS JOIN LATERAL sirf_financeiro.debitos(parc.unif_id, sirf_financeiro.agora()) deb
                     WHERE parc.acordo_lanc_id = r.lanc_id AND parc.lanc_id = i.lanc_id AND parc.id = deb.id
                     ORDER BY parc.num_parcela ASC
                  LOOP
                    IF v_residual <= 0 THEN
                      v_residual := 0;
                      v_infor := concat(v_infor, ' Remanescente do Acordo R$', v_residual);
                      v_past_id := 'R'; v_status := 'A'; v_abat := 0;
                    ELSIF v_residual >= pp.vlr_total THEN
                      v_infor := concat(v_infor, ' Valor Residual Parcelamento R$', v_residual, ', Valor Origem atualizado R$',
                                        pp.vlr_total, '- Quitado - Residual: R$', round(v_residual - pp.vlr_total, 2));
                      v_residual := v_residual - pp.vlr_total;
                      v_status := 'P'; v_abat := 0; v_past_id := 'PA';
                      INSERT INTO sirf_financeiro.rf_parcela_abatimentos (parc_id, aplicacao_em, valor, acordo_lanc_id)
                      VALUES (pp.id, 'T', pp.vlr_total, r.lanc_id);
                    ELSIF v_residual < pp.vlr_total THEN
                      v_infor := concat(v_infor, ' Valor Residual Parcelamento R$', v_residual, ' Valor Origem atualizado R$',
                                        pp.vlr_total, ' -  Residual: 0');
                      v_past_id := 'R'; v_status := 'A';
                      v_infor_abat := sirf_financeiro.calcula_abatimento_encargos(pp.id, r.lanc_id, v_residual, pp.vlr_parcela,
                                        pp.vlr_correcao, pp.vlr_multa, pp.vlr_juros, pp.vlr_honorarios, v_infor_abat);
                      v_infor := concat(v_infor, ' ', v_infor_abat);
                      v_abat := 1;
                    END IF;

                    UPDATE sirf_financeiro.rf_parcelas
                       SET alterado_por = sirf_financeiro.usuario_atual(), alterado_em = sirf_financeiro.agora(),
                           acordo_lanc_id = NULL, rppi_id = NULL, past_id = v_past_id, status = v_status
                     WHERE id = pp.id;

                    IF v_abat = 1 THEN
                      v_residual := 0;
                    END IF;
                    SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(pp.id,
                             concat('Acordo ', r.exercicio, '.', r.titr_id, '.', r.num_lancamento, ' foi cancelado.', v_infor),
                             p_observacoes);
                    IF NOT v_hist.ok THEN
                      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
                    END IF;
                    UPDATE sirf_financeiro.rf_parcela_abatimentos SET pahi_id = v_hist.p_pahi_id
                     WHERE parc_id = pp.id AND acordo_lanc_id = r.lanc_id;
                    v_infor := NULL;
                  END LOOP;
                END LOOP;
              ELSE
                FOR i IN SELECT parc.* FROM sirf_financeiro.rf_parcelas parc WHERE parc.acordo_lanc_id = p_lanc_id LOOP
                  SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(i.id, 'Acordo foi cancelado.', p_observacoes);
                  IF NOT v_hist.ok THEN
                    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
                  END IF;
                  UPDATE sirf_financeiro.rf_parcelas
                     SET acordo_lanc_id = NULL, rppi_id = NULL, alterado_por = sirf_financeiro.usuario_atual(),
                         alterado_em = sirf_financeiro.agora()
                   WHERE id = i.id;
                END LOOP;
              END IF;
            END IF;
          END IF;
        ELSIF p_parc_id IS NOT NULL THEN
          IF v_is_parcelamento_ativo THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel cancelar esta parcela, pois a mesma esta em um acordo ativo.');
          END IF;
          IF r.status = 'P' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel cancelar esta parcela, pois a mesma encontra-se paga.');
          END IF;
          IF r.status = 'C' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel cancelar esta parcela, pois a mesma encontra-se cancelada.');
          END IF;
          IF r.status = 'S' THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel cancelar esta parcela, pois a mesma encontra-se suspensa.');
          END IF;
        END IF;
      END IF;
    END LOOP;
  ELSE
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esse status de parcela nao pertence ao grupo de cancelamento.');
  END IF;

  IF p_msg_erro IS NULL AND v_total_parcelas_canceladas = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi cancelada nenhuma parcela, verifique o numero de lancamento ou a identificacao da parcela.');
  END IF;
  -- Sem ROLLBACK no Oracle: o que já foi cancelado fica, mesmo com erro
  ok := p_msg_erro IS NULL;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.cancelar_abatimento_origem(
  p_lanc_id numeric, OUT p_msg_erro text, OUT ok boolean, p_observacoes text DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  i      record;
  r_comp record;
  v_hist record;
BEGIN
  FOR i IN SELECT id FROM sirf_financeiro.rf_parcelas WHERE acordo_lanc_id = p_lanc_id LOOP
    FOR r_comp IN
      SELECT paco.* FROM sirf_financeiro.rf_parcela_composicao_hist paco
       WHERE pahi_id = (SELECT min(id) FROM sirf_financeiro.rf_parcela_historicos pahi
                         WHERE pahi.parc_id = i.id AND acordo_lanc_id = p_lanc_id)
    LOOP
      UPDATE sirf_financeiro.rf_parcela_composicao SET valor = r_comp.valor
       WHERE parc_id = r_comp.parc_id AND rubr_id = r_comp.rubr_id;
    END LOOP;

    UPDATE sirf_financeiro.rf_parcelas
       SET vlr_parcela = (SELECT sum(valor) FROM sirf_financeiro.rf_parcela_composicao WHERE parc_id = i.id),
           alterado_por = sirf_financeiro.usuario_atual(), alterado_em = sirf_financeiro.agora()
     WHERE id = i.id;

    SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(i.id,
             'Acordo foi cancelado e sem abatimento das origens.', p_observacoes);
    IF NOT v_hist.ok THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
    END IF;
  END LOOP;
  ok := p_msg_erro IS NULL;
END;
$$;
-- =============================================================================
-- Dívida ativa, ajuizamento, baixa, boletos e alterações de parcela
-- =============================================================================

CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_busca_livro_cda(p_livro numeric, p_qtd_folha numeric, p_qtd_folha_livro numeric)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  v_folha numeric;
  v_qtd   numeric;
BEGIN
  SELECT coalesce(max(num_folha_cda), 1) INTO v_folha FROM sirf_financeiro.rf_parcelas WHERE livro = p_livro;
  SELECT count(DISTINCT concat(cda_numero, cda_ano)) INTO v_qtd
    FROM sirf_financeiro.rf_parcelas WHERE livro = p_livro AND num_folha_cda = v_folha;
  IF v_folha < p_qtd_folha_livro OR (v_folha = p_qtd_folha_livro AND v_qtd < p_qtd_folha) THEN
    RETURN p_livro;
  END IF;
  RETURN p_livro + 1;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_busca_folha_cda(p_livro numeric, p_qtd_folha numeric, p_cda_ano numeric)
RETURNS numeric LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
DECLARE
  v_folha numeric;
  v_qtd   numeric;
BEGIN
  SELECT coalesce(max(num_folha_cda), 1) INTO v_folha
    FROM sirf_financeiro.rf_parcelas WHERE livro = p_livro AND cda_ano = p_cda_ano;
  SELECT count(DISTINCT concat(cda_numero, cda_ano)) INTO v_qtd
    FROM sirf_financeiro.rf_parcelas WHERE livro = p_livro AND num_folha_cda = v_folha;
  IF v_qtd < p_qtd_folha THEN
    RETURN v_folha;
  END IF;
  RETURN v_folha + 1;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.inscreve_da(
  p_lanc_id numeric, INOUT p_livro numeric,
  OUT p_cda_ano numeric, OUT p_cda_numero numeric, OUT p_msg_erro text, OUT ok boolean,
  p_num_proc_adm_cda numeric DEFAULT NULL, p_ano_proc_adm_cda numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r                   sirf_financeiro.rf_parcelas%ROWTYPE;
  c                   record;
  v_hist              record;
  v_cda_ano           numeric;
  v_cda_numero        numeric;
  v_inscreve_da       text := 'N';
  v_cda_dat_inscricao timestamp := sirf_financeiro.hoje();
  v_dat_limit         numeric;
  v_mes_limit         numeric;
  t_parametros        jsonb;
  v_qtde_folha        numeric;
  v_qtde_folha_livro  numeric;
  v_cdas_folha        numeric;
  v_rc                bigint;
BEGIN
  t_parametros := sirf_financeiro.carrega_parametros();
  BEGIN
    IF coalesce(p_livro, 0) = 0 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Numero do Livro é obrigatorio para inscricao em Divida Ativa.');
    ELSE
      v_cda_ano          := extract(year FROM v_cda_dat_inscricao);
      v_qtde_folha_livro := sirf_financeiro.par(t_parametros, 'FOLHAS_POR_LIVRO');
      v_qtde_folha       := sirf_financeiro.par(t_parametros, 'CDAS_POR_FOLHA');
      v_dat_limit        := sirf_financeiro.par(t_parametros, 'DATA_LIMIT_INSCRICAO_DA');
      v_mes_limit        := sirf_financeiro.par(t_parametros, 'MES_LIMIT_INSCRICAO_DA');

      IF v_qtde_folha IS NOT NULL THEN
        v_cdas_folha := sirf_financeiro.fnc_busca_folha_cda(p_livro, v_qtde_folha, v_cda_ano);
      END IF;
      IF v_dat_limit IS NOT NULL THEN
        v_cda_dat_inscricao := make_date(extract(year FROM sirf_financeiro.agora())::int, v_mes_limit::int, v_dat_limit::int);
      END IF;

      FOR r IN SELECT p.* FROM sirf_financeiro.rf_parcelas p, sirf_financeiro.rf_tipo_tributo t
                WHERE t.id = p.titr_id AND p.lanc_id = p_lanc_id AND p.status = 'A' AND p.fase = 'N'
                  AND p.dat_vencimento < v_cda_dat_inscricao AND t.inscreve_da = 'S'
                  AND coalesce(p.sta_cota_unica, 'N') = 'N' LOOP
        IF r.status = 'P' THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta parcela nao pode ser inscrita em DIVIDA pois esta paga.');
        ELSIF r.status = 'C' THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta parcela nao pode ser inscrita em DIVIDA pois esta cancelada.');
        ELSIF r.past_id = 'SA' THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta parcela nao pode ser inscrita em DIVIDA pois esta suspensa.');
        END IF;
        IF r.fase = 'D' THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta parcela nao pode ser inscrita em DIVIDA pois ja esta inscrita.');
        ELSIF r.fase = 'E' THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta parcela nao pode ser inscrita em DIVIDA pois ja esta executada judicialmente.');
        END IF;
        IF r.dat_vencimento >= v_cda_dat_inscricao THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta parcela passivel de inscricao em divida pois nao esta vencida.');
        END IF;

        SELECT inscreve_da INTO v_inscreve_da FROM sirf_financeiro.rf_tipo_tributo WHERE id = r.titr_id;
        IF NOT FOUND THEN v_inscreve_da := 'N'; END IF;
        IF v_inscreve_da = 'N' THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Este tipo de tributo nao é passivel de inscricao em divida ativa.');
        END IF;

        IF p_msg_erro IS NULL THEN
          -- BUG ORACLE: passa r.fase no parâmetro p_adere_ppi (sem efeito: fase nunca é 'S')
          SELECT * INTO c FROM sirf_financeiro.calcula_encargos(r.id, r.titr_id, r.dat_lancamento, r.dat_vencimento,
                   r.fase, r.incide_selic, v_cda_dat_inscricao, r.fase, NULL, t_parametros);
          IF v_cda_numero IS NULL THEN
            v_cda_numero := sirf_financeiro.reserva_numeracao('CDAS', v_cda_ano, NULL, NULL, NULL);
          END IF;
          UPDATE sirf_financeiro.rf_parcelas
             SET fase = 'D', dat_fase = v_cda_dat_inscricao, cda_ano = v_cda_ano, cda_numero = v_cda_numero,
                 livro = p_livro, cda_principal = c.p_valor, cda_correcao = c.p_correcao, cda_multa = c.p_multa,
                 cda_juros = c.p_juros, cda_dat_inscricao = v_cda_dat_inscricao, alterado_em = sirf_financeiro.agora(),
                 alterado_por = sirf_financeiro.usuario_atual(), num_proc_adm_cda = p_num_proc_adm_cda,
                 ano_proc_adm_cda = p_ano_proc_adm_cda, num_folha_cda = v_cdas_folha
           WHERE id = r.id;

          UPDATE sirf_financeiro.rf_parcela_composicao SET fase = 'D' WHERE parc_id = r.id;
          GET DIAGNOSTICS v_rc = ROW_COUNT;
          IF v_rc > 0 THEN
            SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, 'Parcela foi inscrita em divida ativa.', NULL);
            IF NOT v_hist.ok THEN
              p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
            END IF;
          END IF;
        END IF;
      END LOOP;

      IF v_qtde_folha_livro IS NOT NULL THEN
        p_livro := sirf_financeiro.fnc_busca_livro_cda(p_livro, v_qtde_folha, v_qtde_folha_livro);
      END IF;
    END IF;

    p_cda_ano := v_cda_ano;
    p_cda_numero := v_cda_numero;

    IF p_msg_erro IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
  ok := p_msg_erro IS NULL;
END;
$$;

-- Rotinas em lote com COMMIT no meio: PROCEDURE (rodar com CALL, fora de transação)
CREATE OR REPLACE PROCEDURE sirf_financeiro.inscreve_da_geral(
  INOUT p_livro numeric, p_inscreve_do_exercicio text, p_exercicio numeric, p_titr_id numeric,
  INOUT p_qtd_inscrito numeric DEFAULT NULL,
  p_num_proc_adm_cda numeric DEFAULT NULL, p_ano_proc_adm_cda numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r              record;
  v_res          record;
  v_qtd_inscrito numeric := 0;
BEGIN
  FOR r IN SELECT DISTINCT lanc_id
             FROM sirf_financeiro.rf_parcelas p, sirf_financeiro.rf_tipo_tributo t
            WHERE p.titr_id = t.id AND p.status = 'A' AND p.fase = 'N'
              AND p.exercicio = coalesce(p_exercicio, p.exercicio)
              AND p.titr_id = coalesce(p_titr_id, p.titr_id)
              AND ((p_inscreve_do_exercicio = 'S')
                   OR (p_inscreve_do_exercicio = 'N') AND p.exercicio != extract(year FROM sirf_financeiro.agora()))
              AND dat_vencimento < sirf_financeiro.hoje()
              AND t.inscreve_da = 'S' AND p.sta_cota_unica = 'N'
            ORDER BY p.lanc_id ASC LOOP
    SELECT * INTO v_res FROM sirf_financeiro.inscreve_da(r.lanc_id, p_livro, p_num_proc_adm_cda, p_ano_proc_adm_cda);
    p_livro := v_res.p_livro;
    IF v_res.ok THEN
      v_qtd_inscrito := v_qtd_inscrito + 1;
    END IF;
    IF mod(v_qtd_inscrito, 1000) = 0 THEN
      COMMIT;
    END IF;
  END LOOP;
  COMMIT;
  p_qtd_inscrito := v_qtd_inscrito;
END;
$$;

CREATE OR REPLACE PROCEDURE sirf_financeiro._atualiza_cda(p_cda_ano numeric, p_recalcula_original boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r            sirf_financeiro.rf_parcelas%ROWTYPE;
  c            record;
  v_dat_base   timestamp;
  v_contador   numeric := 0;
  t_parametros jsonb := sirf_financeiro.carrega_parametros();
BEGIN
  FOR r IN SELECT * FROM sirf_financeiro.rf_parcelas
            WHERE fase IN ('D', 'E') AND sta_cota_unica = 'N'
              AND (p_recalcula_original OR cda_ano = coalesce(p_cda_ano, cda_ano)) LOOP
    IF p_recalcula_original THEN                        -- CALC_DIVIDA_CDA
      SELECT * INTO c FROM sirf_financeiro.calcula_encargos(r.id, r.titr_id, r.dat_lancamento, r.dat_vencimento,
               r.fase, r.incide_selic, r.cda_dat_inscricao, r.fase, NULL, t_parametros);
      UPDATE sirf_financeiro.rf_parcelas
         SET cda_principal = c.p_valor, cda_correcao = c.p_correcao, cda_multa = c.p_multa, cda_juros = c.p_juros,
             cda_principal_atu = c.p_valor, cda_correcao_atu = c.p_correcao, cda_multa_atu = c.p_multa,
             cda_juros_atu = c.p_juros
       WHERE id = r.id;
    ELSE                                                -- ATUALIZA_DIVIDA
      v_dat_base := sirf_financeiro.hoje();
      IF r.status IN ('A', 'C') THEN
        IF r.status = 'C' THEN
          v_dat_base := date_trunc('day', r.dat_status);
        END IF;
        SELECT * INTO c FROM sirf_financeiro.calcula_encargos(r.id, r.titr_id, r.dat_lancamento, r.dat_vencimento,
                 r.fase, r.incide_selic, v_dat_base, r.fase, NULL, t_parametros);
        UPDATE sirf_financeiro.rf_parcelas
           SET cda_principal_atu = c.p_valor, cda_correcao_atu = c.p_correcao, cda_multa_atu = c.p_multa,
               cda_juros_atu = c.p_juros, cda_dat_enc_atu = v_dat_base
         WHERE id = r.id;
        IF to_char(v_dat_base, 'DDMM') = '3112' THEN
          UPDATE sirf_financeiro.rf_parcelas
             SET cda_principal_totdiv = c.p_valor, cda_correcao_totdiv = c.p_correcao, cda_multa_totdiv = c.p_multa,
                 cda_juros_totdiv = c.p_juros, cda_dat_totdiv = v_dat_base
           WHERE id = r.id;
        END IF;
      ELSE
        UPDATE sirf_financeiro.rf_parcelas
           SET cda_principal_atu = cda_principal, cda_correcao_atu = cda_correcao, cda_multa_atu = cda_multa,
               cda_juros_atu = cda_juros, cda_dat_enc_atu = v_dat_base
         WHERE id = r.id;
        IF to_char(v_dat_base, 'DDMM') = '3112' THEN
          UPDATE sirf_financeiro.rf_parcelas
             SET cda_principal_totdiv = cda_principal, cda_correcao_totdiv = cda_correcao, cda_multa_totdiv = cda_multa,
                 cda_juros_totdiv = cda_juros, cda_dat_totdiv = v_dat_base
           WHERE id = r.id;
        END IF;
      END IF;
    END IF;
    -- BUG ORACLE: v_contador nunca é somado, então dava COMMIT a cada linha. Mantido.
    IF mod(v_contador, 1000) = 0 THEN
      COMMIT;
    END IF;
  END LOOP;
  COMMIT;
END;
$$;

CREATE OR REPLACE PROCEDURE sirf_financeiro.atualiza_divida(p_cda_ano numeric)
LANGUAGE plpgsql AS $$ BEGIN CALL sirf_financeiro._atualiza_cda(p_cda_ano, false); END; $$;

CREATE OR REPLACE PROCEDURE sirf_financeiro.calc_divida_cda()
LANGUAGE plpgsql AS $$ BEGIN CALL sirf_financeiro._atualiza_cda(NULL, true); END; $$;

-- -----------------------------------------------------------------------------
-- Baixa de pagamento
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.baixar_parcela(
  p_parc_id numeric, p_vlr_pago numeric, p_dat_pagamento timestamp, p_bdam_numero numeric,
  OUT t_rubricas sirf_financeiro.row_rubrica[], OUT p_msg_erro text, OUT p_pahi_id numeric, OUT ok boolean,
  p_baixa_manual text DEFAULT NULL, p_data_arquivo_baixa timestamp DEFAULT NULL,
  p_data_credito timestamp DEFAULT NULL, p_seq_registro_baixa numeric DEFAULT NULL,
  p_lote_baixa numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r                       sirf_financeiro.rf_parcelas%ROWTYPE;
  c                       record;
  j                       record;
  k                       record;
  v_hist                  record;
  rb                      sirf_financeiro.row_rubrica;
  v_vlr_apurado           numeric;
  v_vlr_apurado_encargos  numeric := 0;
  v_vlr_residuo_bp        numeric;
  v_tolerancia            numeric;
  v_past_id               text;
  v_status                text;
  v_anotacao              text;
  v_vlr_tot_pago          numeric;
  v_qtd_pagos             numeric;
  v_vlr_tot_pago_origem   numeric;
  v_qtd_pagos_origem      numeric;
  v_vlr_lancamento_origem numeric;
  v_quita_origem          text;
  v_quita_origem_origem   text;
  v_tot_parcelas_origem   numeric;
  v_param_tolerancia      numeric;
  t_parametros            jsonb;
BEGIN
  t_parametros := sirf_financeiro.carrega_parametros();
  t_rubricas := '{}';
  BEGIN
    IF p_bdam_numero IS NULL AND p_baixa_manual IS NULL THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Numero BDAM e obrigatorio para baixar uma parcela.');
    END IF;

    IF p_msg_erro IS NULL THEN
      SELECT * INTO r FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
      IF NOT FOUND THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcela nao foi encontrada.');
      ELSE
        IF r.status != 'P' THEN
          SELECT * INTO c FROM sirf_financeiro.calcula_encargos(r.id, r.titr_id, r.dat_lancamento, r.dat_vencimento,
                   r.fase, r.incide_selic, p_dat_pagamento, r.fase, NULL, t_parametros);
          t_rubricas := coalesce(c.t_rubricas, '{}');
          v_vlr_apurado := 0;
          v_vlr_apurado_encargos := 0;
          FOREACH rb IN ARRAY t_rubricas LOOP
            v_vlr_apurado := v_vlr_apurado + rb.valor;
            IF rb.tipo_vinculo != 'P' THEN
              v_vlr_apurado_encargos := v_vlr_apurado_encargos + rb.valor;
            END IF;
          END LOOP;

          IF v_vlr_apurado < p_vlr_pago THEN
            v_past_id := 'PH'; v_status := 'P';
            v_anotacao := 'Foi efetuado um pagamento a maior do que o apurado.';
          ELSIF v_vlr_apurado = p_vlr_pago THEN
            v_past_id := 'P'; v_status := 'P';
            v_anotacao := 'Pagamento de parcela.';
          ELSIF v_vlr_apurado > p_vlr_pago THEN
            v_tolerancia := 100 - ((p_vlr_pago / v_vlr_apurado) * 100);
            -- tolerância em reais, parametrizada por município
            v_param_tolerancia := coalesce(sirf_financeiro.par(t_parametros, 'TOLERANCIA_BAIXA'), 10);
            IF (v_vlr_apurado - p_vlr_pago) > v_param_tolerancia THEN
              v_past_id := 'AP'; v_status := 'P';
              v_anotacao := concat('Efetuado um pagamento a menor e fora dos parametros de tolerancia estabelecido de R$ ',
                                   to_char(v_param_tolerancia, 'fm999G990D00'), ', a diferenca foi lancada na parcela.');
            ELSE
              v_past_id := 'PL'; v_status := 'P';
              v_anotacao := concat('Efetuado o pagamento a menor dentro dos parametros de tolerancia estabelecido de R$ ',
                                   to_char(v_param_tolerancia, 'fm999G990D00'), '.');
            END IF;
            -- Encargos apurados maiores que o pago: tira os acessórios da análise
            IF v_vlr_apurado_encargos >= p_vlr_pago THEN
              t_rubricas := sirf_financeiro.rubricas_so_principal(t_rubricas);
            END IF;
          END IF;

          IF p_baixa_manual IS NOT NULL AND p_baixa_manual != 'BP' THEN
            v_past_id := p_baixa_manual; v_status := 'P';
            v_anotacao := 'Realizada a baixa manual da parcela.';
          ELSIF p_baixa_manual IS NOT NULL AND p_baixa_manual = 'BP' THEN
            v_past_id := p_baixa_manual; v_status := 'A';
            v_anotacao := 'Realizada a baixa parcial da parcela. O valor baixado é menor que o valor corrigido até a data do pagamento.';
          END IF;
        ELSE
          DELETE FROM sirf_financeiro.rf_parcela_composicao WHERE tipo_vinculo != 'P' AND parc_id = p_parc_id;
          v_past_id := 'PD'; v_status := 'P';
          v_anotacao := 'Esta parcela esta paga, foi registrado como pagamento duplicado.';
        END IF;

        UPDATE sirf_financeiro.rf_parcelas
           SET vlr_pagamento = p_vlr_pago, past_id = v_past_id, status = v_status, dat_status = p_dat_pagamento,
               bdam_numero = p_bdam_numero, data_pagto = p_dat_pagamento, data_arquivo_baixa = p_data_arquivo_baixa,
               data_credito = p_data_credito, seq_registro_baixa = p_seq_registro_baixa, lote_baixa = p_lote_baixa
         WHERE id = p_parc_id;

        PERFORM sirf_financeiro.calibra_parcela(r.id, r.vlr_parcela, p_vlr_pago, t_rubricas);

        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, v_anotacao, NULL);
        IF NOT v_hist.ok THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
        END IF;

        IF v_past_id = 'AP' THEN
          v_past_id := 'A'; v_status := 'A';
          UPDATE sirf_financeiro.rf_parcelas
             SET vlr_pagamento = 0, past_id = v_past_id, status = v_status, dat_status = p_dat_pagamento,
                 vlr_parcela = round(v_vlr_apurado - p_vlr_pago, 2)
           WHERE id = p_parc_id;
          DELETE FROM sirf_financeiro.rf_parcela_composicao WHERE parc_id = p_parc_id AND tipo_vinculo != 'P';
          -- Oracle: se o bloco acima já tinha apagado rubricas, ler o índice apagado dava NO_DATA_FOUND
          t_rubricas := sirf_financeiro.rubricas_so_principal(t_rubricas);
          PERFORM sirf_financeiro.calibra_parcela(r.id, r.vlr_parcela, round(v_vlr_apurado - p_vlr_pago, 2), t_rubricas);
          v_anotacao := 'Registrado o pagamento a menor e alterado a parcela com o saldo de pagamento.';
          SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, v_anotacao, NULL);
          IF NOT v_hist.ok THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
          END IF;

        ELSIF v_past_id = 'BP' THEN
          v_status := 'A';
          v_vlr_residuo_bp := round((1 - (p_vlr_pago / v_vlr_apurado)) * r.vlr_parcela, 2);
          UPDATE sirf_financeiro.rf_parcelas
             SET vlr_pagamento = 0, past_id = v_past_id, status = v_status, dat_status = p_dat_pagamento,
                 vlr_parcela = v_vlr_residuo_bp
           WHERE id = p_parc_id;
          DELETE FROM sirf_financeiro.rf_parcela_composicao WHERE parc_id = p_parc_id AND tipo_vinculo != 'P';
          t_rubricas := sirf_financeiro.rubricas_so_principal(t_rubricas);
          PERFORM sirf_financeiro.calibra_parcela(r.id, r.vlr_parcela, v_vlr_residuo_bp, t_rubricas);
          v_anotacao := 'Registrado baixa parcial menor que o valor corrigido até a data do pagamento e alterado a parcela com o saldo de pagamento proporcionalizado.';
          SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, v_anotacao, NULL);
          IF NOT v_hist.ok THEN
            p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
          END IF;

        ELSE
          UPDATE sirf_financeiro.rf_parcelas
             SET cda_principal_atu = cda_principal, cda_correcao_atu = cda_correcao,
                 cda_multa_atu = cda_multa, cda_juros_atu = cda_juros
           WHERE id = p_parc_id;
          t_rubricas := '{}';

          IF v_status = 'P' AND v_past_id != 'PD' AND p_msg_erro IS NULL THEN
            SELECT coalesce(sum(vlr_parcela), 0), count(*) INTO v_vlr_tot_pago, v_qtd_pagos
              FROM sirf_financeiro.rf_parcelas WHERE lanc_id = r.lanc_id AND status IN ('P');
            v_quita_origem := CASE WHEN r.tot_parcelas = v_qtd_pagos THEN 'S' ELSE 'N' END;

            FOR j IN SELECT id, vlr_parcela_original, vlr_parcela, lanc_id
                       FROM sirf_financeiro.rf_parcelas WHERE acordo_lanc_id = r.lanc_id
                     UNION
                     SELECT parc_id, vlr_parcela_original, vlr_parcela, lanc_id
                       FROM sirf_financeiro.rf_parcela_historicos WHERE acordo_lanc_id = r.lanc_id LOOP
              UPDATE sirf_financeiro.rf_parcelas
                 SET vlr_parcela = round(vlr_parcela_original * (1 - (v_vlr_tot_pago / r.vlr_lancamento)), 2),
                     past_id = CASE WHEN v_quita_origem = 'S' THEN 'PA' ELSE 'R' END,
                     status = CASE WHEN v_quita_origem = 'S' THEN 'P' ELSE 'A' END,
                     dat_status = p_dat_pagamento
               WHERE id = j.id;
              PERFORM sirf_financeiro.calibra_parcela(j.id, j.vlr_parcela,
                        round(j.vlr_parcela_original * (1 - (v_qtd_pagos / r.tot_parcelas)), 2), t_rubricas);
              v_anotacao := CASE WHEN v_quita_origem = 'S' THEN 'Origem quitada pelo pagamento do acordo'
                                 ELSE 'Realizado o abatimento e apurado o saldo remanescente.' END;
              SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(j.id, v_anotacao, NULL);
              IF NOT v_hist.ok THEN
                p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
              END IF;

              -- Agregação de parcelamento: baixa também a origem da origem
              SELECT coalesce(sum(vlr_parcela), 0), count(*) INTO v_vlr_tot_pago_origem, v_qtd_pagos_origem
                FROM sirf_financeiro.rf_parcelas WHERE lanc_id = j.lanc_id AND status IN ('P');

              SELECT DISTINCT tot_parcelas, vlr_lancamento INTO v_tot_parcelas_origem, v_vlr_lancamento_origem
                FROM sirf_financeiro.rf_parcelas WHERE lanc_id = j.lanc_id LIMIT 1;
              IF NOT FOUND THEN
                v_tot_parcelas_origem := 9999999999;
                v_vlr_lancamento_origem := 1;
              END IF;
              v_quita_origem_origem := CASE WHEN v_tot_parcelas_origem = v_qtd_pagos_origem THEN 'S' ELSE 'N' END;

              FOR k IN SELECT id, vlr_parcela_original, vlr_parcela, lanc_id
                         FROM sirf_financeiro.rf_parcelas WHERE acordo_lanc_id = j.lanc_id
                       UNION
                       SELECT parc_id, vlr_parcela_original, vlr_parcela, lanc_id
                         FROM sirf_financeiro.rf_parcela_historicos WHERE acordo_lanc_id = j.lanc_id LOOP
                UPDATE sirf_financeiro.rf_parcelas
                   SET vlr_parcela = round(vlr_parcela_original * (1 - (v_vlr_tot_pago_origem / v_vlr_lancamento_origem)), 2),
                       past_id = CASE WHEN v_quita_origem_origem = 'S' THEN 'PA' ELSE 'R' END,
                       status = CASE WHEN v_quita_origem_origem = 'S' THEN 'P' ELSE 'A' END,
                       dat_status = p_dat_pagamento
                 WHERE id = k.id;
                PERFORM sirf_financeiro.calibra_parcela(k.id, k.vlr_parcela,
                          round(k.vlr_parcela_original * (1 - (v_qtd_pagos_origem / v_tot_parcelas_origem)), 2), t_rubricas);
                -- BUG ORACLE: a anotação usa v_quita_origem (do acordo) e não v_quita_origem_origem
                v_anotacao := CASE WHEN v_quita_origem = 'S' THEN 'Origem quitada pelo pagamento do acordo'
                                   ELSE 'Realizado o abatimento e apurado o saldo remanescente.' END;
                SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(k.id, v_anotacao, NULL);
                IF NOT v_hist.ok THEN
                  p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
                END IF;
              END LOOP;
            END LOOP;
          END IF;

          -- Agregação paga fora da validade com valor a menor: abate a origem
          IF v_status = 'A' AND v_past_id = 'A' AND p_msg_erro IS NULL AND r.titr_id = 41 AND r.acordo_numero IS NULL THEN
            SELECT coalesce(sum(vlr_parcela), 0), count(*) INTO v_vlr_tot_pago_origem, v_qtd_pagos_origem
              FROM sirf_financeiro.rf_parcelas p
             WHERE lanc_id = r.lanc_id AND status = 'A' AND acordo_numero IS NULL
               AND EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcelas WHERE acordo_lanc_id = p.lanc_id);
            FOR j IN SELECT id, vlr_parcela_original, vlr_parcela, lanc_id
                       FROM sirf_financeiro.rf_parcelas WHERE acordo_lanc_id = r.lanc_id
                     UNION
                     SELECT parc_id, vlr_parcela_original, vlr_parcela, lanc_id
                       FROM sirf_financeiro.rf_parcela_historicos WHERE acordo_lanc_id = r.lanc_id LOOP
              UPDATE sirf_financeiro.rf_parcelas
                 SET vlr_parcela = round(vlr_parcela_original * (1 - (v_vlr_tot_pago_origem / r.vlr_lancamento)), 2),
                     past_id = 'R', status = 'A', dat_status = p_dat_pagamento
               WHERE id = j.id;
              PERFORM sirf_financeiro.calibra_parcela(j.id, j.vlr_parcela,
                        round(j.vlr_parcela_original * (1 - (v_vlr_tot_pago_origem / r.tot_parcelas)), 2), t_rubricas);
              SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(j.id,
                       'Realizado o abatimento e apurado o saldo remanescente.', NULL);
              IF NOT v_hist.ok THEN
                p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
              END IF;
            END LOOP;
          END IF;

          IF r.sta_cota_unica = 'S' AND v_status = 'P' THEN
            FOR j IN SELECT id FROM sirf_financeiro.rf_parcelas WHERE lanc_id = r.lanc_id AND id != r.id LOOP
              UPDATE sirf_financeiro.rf_parcelas SET past_id = 'PU', status = 'P', dat_status = p_dat_pagamento
               WHERE id = j.id;
              SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(j.id, 'Parcela paga por cota unica.', NULL);
              IF NOT v_hist.ok THEN
                p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
              END IF;
            END LOOP;
          END IF;
        END IF;
      END IF;
    END IF;

    IF p_msg_erro IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;

  IF p_parc_id IS NOT NULL THEN
    SELECT min(id) INTO p_pahi_id FROM sirf_financeiro.rf_parcela_historicos
     WHERE parc_id = p_parc_id AND bdam_numero IS NOT NULL AND bdam_numero = p_bdam_numero;
  END IF;
  ok := p_msg_erro IS NULL;
END;
$$;

-- -----------------------------------------------------------------------------
-- Protesto, ajuizamento e Tribunal de Justiça
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.protesto(
  p_parc_id numeric, p_past_id text, p_protocolo text, p_data_protocolo timestamp, p_msg_historico text,
  OUT p_msg text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r      sirf_financeiro.rf_parcelas%ROWTYPE;
  v_hist record;
BEGIN
  ok := false;
  SELECT * INTO r FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
  IF FOUND THEN
    IF p_past_id = 'A' AND r.past_id != 'PO' THEN
      p_msg := sirf_financeiro.add_erro(p_msg, 'A Parcela não está protestada para realizar a desistência do protesto.');
    ELSE
      SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, p_msg_historico, p_msg_historico);
      IF NOT v_hist.ok THEN
        p_msg := sirf_financeiro.add_erro(p_msg, 'Nao foi possivel gravar historico.');
      END IF;
      UPDATE sirf_financeiro.rf_parcelas
         SET past_id = p_past_id, prot_numero = p_protocolo, prot_ano = to_char(p_data_protocolo, 'YYYY'),
             prot_dat_protesto = p_data_protocolo
       WHERE id = r.id;
      ok := true;
    END IF;
  ELSE
    p_msg := sirf_financeiro.add_erro(p_msg, 'Parcela nao foi encontrada.');
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.judicia_municipal(
  p_unif_id numeric, p_cda_numero numeric, p_cda_ano numeric, p_titr_id numeric,
  OUT p_jud_numero numeric, OUT p_jud_ano numeric, OUT p_msg_erro text, OUT ok boolean,
  p_num_proc_adm_jud numeric DEFAULT NULL, p_ano_proc_adm_jud numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r                    sirf_financeiro.rf_parcelas%ROWTYPE;
  c                    record;
  v_hist               record;
  v_jud_numero         numeric;
  v_jud_ano            numeric;
  v_jud_dat_judicial   timestamp := sirf_financeiro.hoje();
  v_qtd_cdas_ajuizadas numeric := 0;
  t_parametros         jsonb := sirf_financeiro.carrega_parametros();
BEGIN
  v_jud_ano := extract(year FROM v_jud_dat_judicial);
  FOR r IN SELECT * FROM sirf_financeiro.rf_parcelas
            WHERE unif_id = p_unif_id AND cda_numero = coalesce(p_cda_numero, cda_numero)
              AND cda_ano = coalesce(p_cda_ano, cda_ano) AND titr_id = coalesce(p_titr_id, titr_id)
              AND status = 'A' AND fase = 'D' AND sta_cota_unica = 'N' LOOP
    IF v_jud_numero IS NULL THEN
      v_jud_numero := sirf_financeiro.reserva_numeracao('JUDICIAL', v_jud_ano, NULL, NULL, NULL);
    END IF;
    SELECT * INTO c FROM sirf_financeiro.calcula_encargos(r.id, r.titr_id, r.dat_lancamento, r.dat_vencimento,
             r.fase, r.incide_selic, v_jud_dat_judicial, r.fase, NULL, t_parametros);
    v_qtd_cdas_ajuizadas := v_qtd_cdas_ajuizadas + 1;
    UPDATE sirf_financeiro.rf_parcelas
       SET fase = 'E', dat_fase = v_jud_dat_judicial, status = 'A', past_id = 'SA', dat_status = v_jud_dat_judicial,
           jud_numero = v_jud_numero, jud_ano = v_jud_ano, jud_dat_judicial = v_jud_dat_judicial,
           jud_principal = c.p_valor, jud_correcao = c.p_correcao, jud_multa = c.p_multa, jud_juros = c.p_juros,
           num_proc_adm_jud = p_num_proc_adm_jud, ano_proc_adm_jud = p_ano_proc_adm_jud
     WHERE id = r.id;
    SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id,
             'Parcela esta em processo de ajuizamento eletronico e esta suspensa.', NULL);
    IF NOT v_hist.ok THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
    END IF;
  END LOOP;

  p_jud_numero := v_jud_numero;
  p_jud_ano := v_jud_ano;
  IF v_qtd_cdas_ajuizadas = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi feito nenhum ajuizamento.');
  END IF;
  ok := p_msg_erro IS NULL;
END;
$$;

-- No Oracle eram duas ATRIBUI_NUMERO_TJ com o mesmo nome (overload). Aqui:
--   atribui_numero_tj      -> pelo número/ano do processo judicial
--   atribui_numero_tj_cda  -> pelo número/ano da CDA
CREATE OR REPLACE FUNCTION sirf_financeiro._atribui_numero_tj(
  p_por_cda boolean, p_num numeric, p_ano numeric, p_jud_dat_tribunal_justica timestamp,
  p_jud_tj_numero text, p_jud_comarca text, p_jud_foro text, p_jud_vara text,
  p_num_proc_adm_jud numeric, p_ano_proc_adm_jud numeric,
  OUT p_msg_erro text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r         sirf_financeiro.rf_parcelas%ROWTYPE;
  v_hist    record;
  v_past_id text;
  v_status  text;
BEGIN
  FOR r IN SELECT * FROM sirf_financeiro.rf_parcelas
            WHERE (p_por_cda AND cda_ano = p_ano AND cda_numero = p_num)
               OR (NOT p_por_cda AND jud_ano = p_ano AND jud_numero = p_num) LOOP
    v_past_id := r.past_id;
    v_status := r.status;
    IF v_status = 'A' THEN
      v_past_id := 'A';
    END IF;
    UPDATE sirf_financeiro.rf_parcelas
       SET jud_tj_numero = p_jud_tj_numero, jud_comarca = p_jud_comarca, jud_foro = p_jud_foro,
           jud_vara = p_jud_vara,
           jud_dat_tribunal_justica = coalesce(p_jud_dat_tribunal_justica, sirf_financeiro.hoje()),
           status = v_status, past_id = v_past_id, fase = 'E', dat_status = sirf_financeiro.hoje(),
           num_proc_adm_jud = CASE WHEN p_por_cda THEN p_num_proc_adm_jud ELSE num_proc_adm_jud END,
           ano_proc_adm_jud = CASE WHEN p_por_cda THEN p_ano_proc_adm_jud ELSE ano_proc_adm_jud END
     WHERE id = r.id;
    IF FOUND THEN
      SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, 'Foi atribuido o numero do Tribunal de Justica.', NULL);
      IF NOT v_hist.ok THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
      END IF;
    ELSE
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi encontrado este numero de processo de ajuizamento.');
    END IF;
  END LOOP;
  ok := p_msg_erro IS NULL;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.atribui_numero_tj(
  p_jud_ano numeric, p_jud_numero numeric, p_jud_dat_tribunal_justica timestamp, p_jud_tj_numero text,
  p_jud_comarca text, p_jud_foro text, p_jud_vara text, OUT p_msg_erro text, OUT ok boolean)
LANGUAGE sql AS $$
  SELECT p_msg_erro, ok FROM sirf_financeiro._atribui_numero_tj(false, p_jud_numero, p_jud_ano,
           p_jud_dat_tribunal_justica, p_jud_tj_numero, p_jud_comarca, p_jud_foro, p_jud_vara, NULL, NULL);
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.atribui_numero_tj_cda(
  p_cda_numero numeric, p_cda_ano numeric, p_jud_dat_tribunal_justica timestamp, p_jud_tj_numero text,
  p_jud_comarca text, p_jud_foro text, p_jud_vara text, OUT p_msg_erro text, OUT ok boolean,
  p_num_proc_adm_jud numeric DEFAULT NULL, p_ano_proc_adm_jud numeric DEFAULT NULL)
LANGUAGE sql AS $$
  SELECT p_msg_erro, ok FROM sirf_financeiro._atribui_numero_tj(true, p_cda_numero, p_cda_ano,
           p_jud_dat_tribunal_justica, p_jud_tj_numero, p_jud_comarca, p_jud_foro, p_jud_vara,
           p_num_proc_adm_jud, p_ano_proc_adm_jud);
$$;

-- -----------------------------------------------------------------------------
-- Nosso número e códigos de barras
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.fnc_gerar_nosso_numero(
  p_parc_id numeric, p_cod_arrecadador numeric, p_cod_convenio numeric, p_cod_agencia numeric,
  p_cod_cedente numeric, INOUT p_msg_erro text, OUT p_identificacao_bancaria numeric, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_identificacao_bancaria numeric;
  v_hist                   record;
BEGIN
  ok := true;
  BEGIN
    v_identificacao_bancaria := sirf_financeiro.reserva_numeracao('IDBANCARIA', p_cod_arrecadador, p_cod_convenio, NULL, NULL);
    UPDATE sirf_financeiro.rf_parcelas
       SET cod_arrecadador = p_cod_arrecadador,
           cod_convenio = CASE WHEN titr_id <> 43 THEN p_cod_convenio ELSE cod_convenio END,
           cod_agencia = p_cod_agencia, cod_cedente = p_cod_cedente,
           identificacao_bancaria = CASE WHEN titr_id <> 43 THEN v_identificacao_bancaria ELSE identificacao_bancaria END
     WHERE id = p_parc_id;
    IF FOUND THEN
      SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(p_parc_id, 'Foi atribuido nova configuracao identificacao bancaria.', NULL);
      IF NOT v_hist.ok THEN
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
        ok := false;
      END IF;
    ELSE
      ok := false;
    END IF;
    IF ok THEN
      p_identificacao_bancaria := v_identificacao_bancaria;
    ELSE
      p_identificacao_bancaria := NULL;
      RAISE EXCEPTION USING ERRCODE = 'SF001';   -- ROLLBACK do Oracle (o COMMIT final saiu)
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.codigo_barras_bloqueto(
  p_parc_id numeric, OUT p_linha_digitavel text, OUT p_codigo_barras text, OUT p_msg_erro text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  rp  sirf_financeiro.rf_parcelas%ROWTYPE;
  rt  sirf_financeiro.rf_tipo_tributo%ROWTYPE;
  c   record;
  v_hist record;
  v_nn   record;
  v_digito_geral text;
  v_codigo_barras text;
  v_bloco text;
  v_p1 text; v_p2 text; v_p3 text; v_p4 text; v_p5 text;
  v_cod_arrecadador numeric;
  v_cod_convenio numeric;
  v_cod_cedente numeric;
  v_identificacao_bancaria numeric;
  v_nosso_numero text;
  v_fator_vencimento text;
  v_valor numeric;
  v_livre text;
BEGIN
  ok := false;
  SELECT * INTO rp FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
  IF NOT FOUND THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcela nao foi encontrada.');
    RETURN;
  END IF;

  v_cod_arrecadador := rp.cod_arrecadador;
  v_cod_cedente := rp.cod_cedente;
  v_cod_convenio := rp.cod_convenio;
  v_identificacao_bancaria := rp.identificacao_bancaria;

  SELECT * INTO rt FROM sirf_financeiro.rf_tipo_tributo WHERE id = rp.titr_id;
  IF NOT FOUND THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Tipo de Tributo nao encontrado.');
  END IF;

  IF coalesce(rt.boleto_valor_atualizado, 'N') = 'S' THEN
    SELECT * INTO c FROM sirf_financeiro.calcula_encargos(p_parc_id, rp.titr_id, rp.dat_lancamento, rp.dat_vencimento,
             rp.fase, rp.incide_selic, sirf_financeiro.agora(), 'N', 0, sirf_financeiro.carrega_parametros());
    v_valor := coalesce(c.p_valor, 0) + coalesce(c.p_correcao, 0) + coalesce(c.p_multa, 0) + coalesce(c.p_juros, 0)
             + coalesce(c.p_honorarios, 0) + coalesce(c.p_custas, 0);
  ELSE
    v_valor := rp.vlr_parcela;
  END IF;

  IF rt.tipo_boleto NOT IN ('B', 'H') THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta funcao é exclusiva para tipos de tributos configurados como BLOQUETO.');
  END IF;
  IF coalesce(rp.cod_arrecadador, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo arrecadador nao esta configurado para este tipo de tributo.');
  END IF;
  IF coalesce(rp.cod_agencia, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo agencia nao esta configurado para este tipo de tributo.');
  END IF;
  IF coalesce(rp.cod_cedente, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo cedente nao esta configurado para este tipo de tributo.');
  END IF;

  IF p_msg_erro IS NULL THEN
    IF v_identificacao_bancaria IS NULL OR rt.cod_convenio != rp.cod_convenio OR v_cod_arrecadador != rt.cod_arrecadador
       OR rp.cod_agencia != rt.cod_agencia OR rp.cod_cedente != rt.cod_cedente THEN
      v_cod_arrecadador := rt.cod_arrecadador;
      v_cod_cedente := rt.cod_cedente;
      v_cod_convenio := CASE WHEN rp.titr_id <> 43 THEN rt.cod_convenio ELSE rp.cod_convenio END;
      IF rp.titr_id <> 43 THEN
        SELECT * INTO v_nn FROM sirf_financeiro.fnc_gerar_nosso_numero(p_parc_id, v_cod_arrecadador, v_cod_convenio,
                 rt.cod_agencia, v_cod_cedente, p_msg_erro);
        p_msg_erro := v_nn.p_msg_erro;
        v_identificacao_bancaria := v_nn.p_identificacao_bancaria;
      END IF;
      UPDATE sirf_financeiro.rf_parcelas
         SET cod_arrecadador = v_cod_arrecadador,
             cod_convenio = CASE WHEN titr_id <> 43 THEN v_cod_convenio ELSE cod_convenio END,
             cod_agencia = rt.cod_agencia, cod_cedente = rt.cod_cedente,
             identificacao_bancaria = CASE WHEN titr_id <> 43 THEN v_identificacao_bancaria ELSE identificacao_bancaria END
       WHERE id = p_parc_id;
      IF FOUND THEN   -- Oracle dava COMMIT aqui
        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(p_parc_id, 'Foi atribuido nova configuracao identificacao bancaria.', NULL);
        IF NOT v_hist.ok THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
        END IF;
      END IF;
    END IF;

    IF rp.dat_vencimento <= timestamp '2025-02-21' THEN
      v_fator_vencimento := to_char(sirf_financeiro.dias(rp.dat_vencimento, timestamp '1997-10-07'), 'fm0000');
    ELSE
      v_fator_vencimento := to_char(sirf_financeiro.dias(rp.dat_vencimento, timestamp '2025-02-22') + 1000, 'fm0000');
    END IF;

    IF v_cod_arrecadador = 104 THEN
      IF (rp.vlr_parcela >= 4000 AND sirf_financeiro.agora() >= timestamp '2018-02-03')
         OR (rp.vlr_parcela >= 2000 AND sirf_financeiro.agora() >= timestamp '2018-02-24')
         OR (rp.vlr_parcela >= 800  AND sirf_financeiro.agora() >= timestamp '2018-03-24')
         OR (rp.vlr_parcela >= 400  AND sirf_financeiro.agora() >= timestamp '2018-05-26')
         OR (rp.vlr_parcela >= 0.01 AND sirf_financeiro.agora() >= timestamp '2018-07-22')
         OR (sirf_financeiro.agora() >= timestamp '2018-09-22') THEN
        v_nosso_numero := '14' || to_char(v_identificacao_bancaria, 'fm000000000000000');   -- registrado
      ELSE
        v_nosso_numero := '24' || to_char(v_identificacao_bancaria, 'fm000000000000000');   -- sem registro
      END IF;
      v_bloco := to_char(v_cod_arrecadador, 'fm000');
      v_livre := to_char(v_cod_cedente, 'fm000000') || sirf_financeiro.mod11_dg(to_char(v_cod_cedente, 'fm000000'), v_cod_arrecadador)
              || substr(v_nosso_numero, 3, 3) || substr(v_nosso_numero, 1, 1) || substr(v_nosso_numero, 6, 3)
              || substr(v_nosso_numero, 2, 1) || substr(v_nosso_numero, 9, 9);
      v_bloco := v_bloco || '9' || v_fator_vencimento || to_char(trunc(v_valor * 100), 'fm0000000000') || v_livre;
      v_bloco := v_bloco || sirf_financeiro.mod11_dg(v_livre, v_cod_arrecadador);   -- SAC 435840
    ELSIF v_cod_arrecadador = 33 THEN
      v_bloco := to_char(v_cod_arrecadador, 'fm000') || '9' || v_fator_vencimento
              || to_char(trunc(v_valor * 100), 'fm0000000000') || '9' || to_char(v_cod_cedente, 'fm0000000')
              || sirf_financeiro.mod11(to_char(v_cod_cedente, 'fm0000000'), v_cod_arrecadador)
              || to_char(v_identificacao_bancaria, 'fm000000000000') || '0' || '101';
    ELSE
      v_nosso_numero := '24' || to_char(v_identificacao_bancaria, 'fm00000000000000');
      IF v_cod_arrecadador = 1 THEN   -- Banco do Brasil
        v_bloco := to_char(v_cod_arrecadador, 'fm000') || '9' || v_fator_vencimento
                || to_char(trunc(v_valor * 100), 'fm0000000000') || to_char(0, 'fm000000')
                || v_cod_convenio::text || lpad(v_identificacao_bancaria::text, 10, '0') || '17';
      ELSE
        v_bloco := to_char(v_cod_arrecadador, 'fm000') || '9'
                || to_char(sirf_financeiro.dias(rp.dat_vencimento, timestamp '1997-10-07'), 'fm0000')
                || to_char(trunc(v_valor * 100), 'fm0000000000') || to_char(v_cod_cedente, 'fm0000000')
                || sirf_financeiro.mod11(to_char(v_cod_cedente, 'fm0000000'), v_cod_arrecadador)
                || substr(v_nosso_numero, 3, 3) || substr(v_nosso_numero, 1, 1) || substr(v_nosso_numero, 6, 3)
                || substr(v_nosso_numero, 2, 1) || substr(v_nosso_numero, 9, 9);
        v_bloco := v_bloco || sirf_financeiro.mod11(substr(v_bloco, 19), v_cod_arrecadador);
      END IF;
    END IF;

    v_digito_geral := sirf_financeiro.mod11(v_bloco, v_cod_arrecadador);
    IF v_digito_geral IS NULL THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel calcular o digito geral.');
    END IF;

    IF p_msg_erro IS NULL THEN
      v_codigo_barras := substr(v_bloco, 1, 4) || v_digito_geral || substr(v_bloco, 5);
      ok := length(v_codigo_barras) = 44;
      IF ok THEN
        v_p1 := to_char(v_cod_arrecadador, 'fm000') || '9' || substr(v_codigo_barras, 20, 5);
        v_p1 := v_p1 || sirf_financeiro.mod10(v_p1);
        v_p2 := substr(v_codigo_barras, 25, 10);
        v_p2 := v_p2 || sirf_financeiro.mod10(v_p2);
        v_p3 := substr(v_codigo_barras, 35, 10);
        v_p3 := v_p3 || sirf_financeiro.mod10(v_p3);
        v_p4 := v_digito_geral;
        v_p5 := substr(v_codigo_barras, 6, 4) || substr(v_codigo_barras, 10, 10);
        p_codigo_barras := v_codigo_barras;
        p_linha_digitavel := substr(v_p1, 1, 5) || '.' || substr(v_p1, 6) || ' ' ||
                             substr(v_p2, 1, 5) || '.' || substr(v_p2, 6) || ' ' ||
                             substr(v_p3, 1, 5) || '.' || substr(v_p3, 6) || ' ' || v_p4 || ' ' || v_p5;
      ELSE
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo de barras nao possui a quantidade exata de 44 digitos.');
      END IF;
    END IF;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.codigo_barras_febraban(
  p_parc_id numeric, OUT p_linha_digitavel text, OUT p_codigo_barras text, OUT p_msg_erro text, OUT ok boolean,
  p_emite_original text DEFAULT 'S', p_data_base timestamp DEFAULT sirf_financeiro.agora())
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  rp  sirf_financeiro.rf_parcelas%ROWTYPE;
  rt  sirf_financeiro.rf_tipo_tributo%ROWTYPE;
  c   record;
  v_hist record;
  v_bloco text;
  v_digito_geral text;
  v_codigo_barras text;
  v_p1 text; v_p2 text; v_p3 text; v_p4 text;
  v_cod_arrecadador numeric;
  v_cod_convenio numeric;
  v_identificacao_bancaria numeric;
  v_vlr_parcela numeric;
  v_dat_vencimento timestamp;
  v_identificador text := '1';
  v_cod_apos_venc text;
  v_cod_ate_venc text;
BEGIN
  ok := false;
  SELECT * INTO rp FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
  IF NOT FOUND THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcela nao foi encontrada.');
    RETURN;
  END IF;

  v_cod_arrecadador := rp.cod_arrecadador;
  v_cod_convenio := rp.cod_convenio;
  v_identificacao_bancaria := rp.identificacao_bancaria;

  SELECT * INTO rt FROM sirf_financeiro.rf_tipo_tributo WHERE id = rp.titr_id;
  IF NOT FOUND THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Tipo de Tributo nao encontrado.');
  END IF;
  v_identificador := coalesce(rt.cod_identificardor_febraban::text, v_identificador);
  v_cod_apos_venc := '8' || v_identificador || '7';
  v_cod_ate_venc  := '8' || v_identificador || '6';

  IF rt.tipo_boleto NOT IN ('F', 'H') THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Esta funcao é exclusiva para tipos de tributos configurados como FEBRABAN.');
  END IF;
  IF coalesce(rp.cod_arrecadador, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo arrecadador nao esta configurado para este tipo de tributo.');
  END IF;
  IF coalesce(rp.cod_agencia, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo agencia nao esta configurado para este tipo de tributo.');
  END IF;
  IF coalesce(rp.cod_cedente, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo cedente nao esta configurado para este tipo de tributo.');
  END IF;
  IF coalesce(rt.cod_convenio_febraban, 0) = 0 THEN
    p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo codigo convenio febraban nao esta configurado para este tipo de tributo.');
  END IF;
  IF v_cod_convenio != rt.cod_convenio_febraban THEN
    SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(p_parc_id,
             concat('Foi atribuido nova configuracao codigo convenio.', v_cod_convenio), NULL);
    IF NOT v_hist.ok THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
    END IF;
  END IF;

  IF p_msg_erro IS NULL THEN
    IF v_identificacao_bancaria IS NULL OR v_cod_convenio != rt.cod_convenio_febraban
       OR v_cod_arrecadador != rt.cod_arrecadador OR rp.cod_agencia != rt.cod_agencia OR rp.cod_cedente != rt.cod_cedente THEN
      v_cod_arrecadador := rt.cod_arrecadador;
      v_cod_convenio := CASE WHEN rp.titr_id <> 43 THEN rt.cod_convenio_febraban ELSE v_cod_convenio END;
      v_identificacao_bancaria := sirf_financeiro.reserva_numeracao('IDBANCARIA', v_cod_arrecadador, v_cod_convenio, NULL, NULL);
      UPDATE sirf_financeiro.rf_parcelas
         SET cod_arrecadador = v_cod_arrecadador,
             cod_convenio = CASE WHEN titr_id <> 43 THEN v_cod_convenio ELSE cod_convenio END,
             cod_agencia = rt.cod_agencia, cod_cedente = rt.cod_cedente,
             identificacao_bancaria = CASE WHEN titr_id <> 43 THEN v_identificacao_bancaria ELSE identificacao_bancaria END
       WHERE id = p_parc_id;
      IF FOUND THEN   -- Oracle dava COMMIT aqui
        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(p_parc_id, 'Foi atribuido nova configuracao identificacao bancaria.', NULL);
        IF NOT v_hist.ok THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel gravar historico.');
        END IF;
      END IF;
    END IF;

    IF length(v_cod_convenio::text) > 4 THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo convenio para febraban está incorreto.');
    END IF;

    v_vlr_parcela := rp.vlr_parcela;
    v_dat_vencimento := rp.dat_vencimento;

    SELECT * INTO c FROM sirf_financeiro.calcula_encargos(p_parc_id, rp.titr_id, rp.dat_lancamento, rp.dat_vencimento,
             rp.fase, rp.incide_selic, coalesce(p_data_base, sirf_financeiro.agora()), 'N', 0,
             sirf_financeiro.carrega_parametros());

    IF rp.sta_cota_unica = 'S' OR rt.recebe_apos_vencimento = 'N' THEN
      v_bloco := v_cod_ate_venc;
      IF rt.boleto_valor_atualizado = 'S' AND p_emite_original = 'N' THEN
        IF rp.dat_vencimento < coalesce(p_data_base, sirf_financeiro.hoje()) THEN
          v_dat_vencimento := coalesce(p_data_base, sirf_financeiro.hoje());
        END IF;
        v_vlr_parcela := coalesce(c.p_valor_corrigido, 0) + coalesce(c.p_multa, 0) + coalesce(c.p_juros, 0)
                       + coalesce(c.p_honorarios, 0) + coalesce(c.p_custas, 0);
      END IF;
    ELSE
      v_bloco := v_cod_apos_venc;
      IF rt.boleto_valor_atualizado = 'S' AND p_emite_original = 'N' THEN
        v_bloco := v_cod_ate_venc;
        IF rp.dat_vencimento < coalesce(p_data_base, sirf_financeiro.hoje()) THEN
          v_dat_vencimento := coalesce(p_data_base, sirf_financeiro.hoje());
        END IF;
        v_vlr_parcela := coalesce(c.p_valor_corrigido, 0) + coalesce(c.p_multa, 0) + coalesce(c.p_juros, 0)
                       + coalesce(c.p_honorarios, 0) + coalesce(c.p_custas, 0);
      ELSIF rt.boleto_valor_atualizado = 'S' AND p_emite_original = 'S' THEN
        v_vlr_parcela := coalesce(c.p_valor, 0);
      END IF;
    END IF;

    v_bloco := v_bloco || to_char(trunc(v_vlr_parcela * 100), 'fm00000000000')
            || lpad(v_cod_convenio::text, 4, '0') || to_char(v_dat_vencimento, 'YYYYMMDD')
            || to_char(v_identificacao_bancaria, 'fm00000000000000000');
    v_digito_geral := sirf_financeiro.mod10(v_bloco);
    IF v_digito_geral IS NULL THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Não foi possivel calcular o digito geral.');
    END IF;
    IF p_msg_erro IS NULL THEN
      v_codigo_barras := substr(v_bloco, 1, 3) || v_digito_geral || substr(v_bloco, 4);
      ok := length(v_codigo_barras) = 44;
      IF ok THEN
        v_p1 := substr(v_codigo_barras, 1, 11);  v_p1 := v_p1 || ' ' || sirf_financeiro.mod10(v_p1);
        v_p2 := substr(v_codigo_barras, 12, 11); v_p2 := v_p2 || ' ' || sirf_financeiro.mod10(v_p2);
        v_p3 := substr(v_codigo_barras, 23, 11); v_p3 := v_p3 || ' ' || sirf_financeiro.mod10(v_p3);
        v_p4 := substr(v_codigo_barras, 34, 11); v_p4 := v_p4 || ' ' || sirf_financeiro.mod10(v_p4);
        p_codigo_barras := v_codigo_barras;
        p_linha_digitavel := v_p1 || ' ' || v_p2 || ' ' || v_p3 || ' ' || v_p4;
      ELSE
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'O codigo de barras nao possui a quantidade exata de 44 digitos.');
      END IF;
    END IF;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.encontra_parcela(
  p_cod_arrecadador numeric, p_cod_convenio numeric, p_identificacao_bancaria numeric,
  OUT p_parc_id numeric, OUT p_tot_parcelas_id numeric, OUT p_parc_ids text, OUT p_msg text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_parc_id numeric;
  v_tmp     numeric;
  h         record;
BEGIN
  p_tot_parcelas_id := 0;
  SELECT id INTO v_tmp FROM sirf_financeiro.rf_parcelas
   WHERE cod_arrecadador = p_cod_arrecadador AND cod_convenio = p_cod_convenio
     AND identificacao_bancaria = p_identificacao_bancaria LIMIT 1;
  IF NOT FOUND THEN
    FOR h IN SELECT DISTINCT parc_id FROM sirf_financeiro.rf_parcela_historicos
              WHERE cod_arrecadador = p_cod_arrecadador AND cod_convenio = p_cod_convenio
                AND identificacao_bancaria = p_identificacao_bancaria
              ORDER BY parc_id ASC LOOP
      v_parc_id := h.parc_id;
      p_tot_parcelas_id := p_tot_parcelas_id + 1;
      p_parc_ids := CASE WHEN p_parc_ids IS NULL THEN v_parc_id::text ELSE p_parc_ids || ',' || v_parc_id END;
    END LOOP;
  ELSE
    v_parc_id := v_tmp;
    p_tot_parcelas_id := 1;
  END IF;

  SELECT id INTO v_tmp FROM sirf_financeiro.rf_parcelas
   WHERE cod_arrecadador = p_cod_arrecadador AND cod_convenio = 21379   -- repactuação
     AND identificacao_bancaria = p_identificacao_bancaria LIMIT 1;
  IF FOUND THEN
    v_parc_id := v_tmp;
    p_tot_parcelas_id := 1;
  END IF;

  p_parc_id := v_parc_id;
  IF p_tot_parcelas_id >= 1 THEN
    ok := true;
    p_parc_ids := NULL;   -- BUG ORACLE: a lista do histórico é montada e depois apagada
  ELSE
    ok := false;
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- Alterações pontuais de parcela
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf_financeiro.alterar_data_vencimento(
  p_parc_id numeric, p_dat_vencimento timestamp, p_msg_historico text, OUT p_msg text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r      sirf_financeiro.rf_parcelas%ROWTYPE;
  v_hist record;
BEGIN
  ok := false;
  BEGIN
    SELECT * INTO r FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
    IF FOUND THEN
      IF r.status = 'A' THEN
        UPDATE sirf_financeiro.rf_parcelas SET dat_vencimento = p_dat_vencimento WHERE id = p_parc_id;
        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, 'Foi alterada a data vencimento da parcela. ', p_msg_historico);
        IF NOT v_hist.ok THEN
          p_msg := sirf_financeiro.add_erro(p_msg, 'Nao foi possivel gravar historico.');
        END IF;
        ok := true;
      ELSE
        p_msg := sirf_financeiro.add_erro(p_msg, 'Nao é possivel alterar data de vencimento de uma parcela que nao esteja ABERTA. ');
      END IF;
    ELSE
      p_msg := sirf_financeiro.add_erro(p_msg, 'Parcela nao foi encontrada.');
    END IF;
    IF NOT ok THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.alterar_valor_parcela(
  p_parc_id numeric, p_vlr_parcela numeric, p_msg_historico text, OUT p_msg text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r      sirf_financeiro.rf_parcelas%ROWTYPE;
  v_hist record;
BEGIN
  ok := false;
  IF p_vlr_parcela < 0 THEN
    p_msg := sirf_financeiro.add_erro(p_msg, 'O novo valor de parcela deve ser maior ou igual a zero. ');
    RETURN;
  END IF;
  BEGIN
    SELECT * INTO r FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
    IF FOUND THEN
      IF r.status = 'A' THEN
        UPDATE sirf_financeiro.rf_parcelas SET vlr_parcela = p_vlr_parcela WHERE id = p_parc_id;
        PERFORM sirf_financeiro.calibra_parcela(r.id, r.vlr_parcela, p_vlr_parcela, '{}');
        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id, 'Foi alterado o valor da parcela. ', p_msg_historico);
        IF NOT v_hist.ok THEN
          p_msg := sirf_financeiro.add_erro(p_msg, 'Nao foi possivel gravar historico.');
        END IF;
        ok := true;
      ELSE
        p_msg := sirf_financeiro.add_erro(p_msg, 'Nao é possivel alterar valor da parcela de uma parcela que nao esteja ABERTA. ');
      END IF;
    ELSE
      p_msg := sirf_financeiro.add_erro(p_msg, 'Parcela nao foi encontrada.');
    END IF;
    IF NOT ok THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.alterar_numero_parcela(
  p_parc_id numeric, p_num_parcela numeric, p_msg_historico text, OUT p_msg text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r      sirf_financeiro.rf_parcelas%ROWTYPE;
  v      numeric;
  v_hist record;
BEGIN
  ok := false;
  IF p_num_parcela NOT BETWEEN 1 AND 9996 THEN
    p_msg := sirf_financeiro.add_erro(p_msg, 'O número da parcela deve ser entre 1 e 9996. ');
    RETURN;
  END IF;
  BEGIN
    SELECT * INTO r FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
    IF FOUND THEN
      IF r.status = 'A' THEN
        SELECT count(1) INTO v FROM sirf_financeiro.rf_parcelas
         WHERE exercicio = r.exercicio AND titr_id = r.titr_id AND num_lancamento = r.num_lancamento
           AND num_parcela = p_num_parcela;
        IF v > 0 THEN
          -- BUG ORACLE: registra o erro mas continua, altera o número e devolve TRUE
          p_msg := sirf_financeiro.add_erro(p_msg, 'Já existe uma parcela com esse número. ');
        END IF;
        UPDATE sirf_financeiro.rf_parcelas SET num_parcela = p_num_parcela WHERE id = p_parc_id;
        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id,
                 concat('Foi alterado o número da parcela ', r.num_parcela, ' para ', p_num_parcela, '.'), p_msg_historico);
        IF NOT v_hist.ok THEN
          p_msg := sirf_financeiro.add_erro(p_msg, 'Nao foi possivel gravar historico.');
        END IF;
        ok := true;
      ELSE
        p_msg := sirf_financeiro.add_erro(p_msg, 'Nao é possivel alterar o número da parcela de uma parcela que nao esteja ABERTA. ');
      END IF;
    ELSE
      p_msg := sirf_financeiro.add_erro(p_msg, 'Parcela nao foi encontrada.');
    END IF;
    IF NOT ok THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION sirf_financeiro.estornar(
  p_parc_id numeric, p_dat_estorno timestamp, OUT p_msg_erro text, OUT ok boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  r      sirf_financeiro.rf_parcelas%ROWTYPE;
  v_hist record;
BEGIN
  BEGIN
    SELECT * INTO r FROM sirf_financeiro.rf_parcelas WHERE id = p_parc_id;
    IF NOT FOUND THEN
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Parcela nao foi encontrada.');
    ELSIF r.status != 'A' THEN
      IF r.acordo_numero IS NULL THEN
        UPDATE sirf_financeiro.rf_parcelas
           SET vlr_pagamento = 0, past_id = 'A', status = 'A', vlr_parcela = vlr_parcela_original,
               dat_status = p_dat_estorno, bdam_numero = NULL
         WHERE id = p_parc_id;
        -- volta o valor original caso a composição esteja zerada
        UPDATE sirf_financeiro.rf_parcela_composicao SET valor = valor_original WHERE parc_id = p_parc_id;
        SELECT * INTO v_hist FROM sirf_financeiro.incluir_historico(r.id,
                 concat('Parcela foi estornada pelo usuario: ', sirf_financeiro.usuario_atual(), '.'), NULL);
        IF NOT v_hist.ok THEN
          p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel gravar historico.');
        END IF;
      ELSE
        p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao e possível estornar parcela de acordo.');
      END IF;
    ELSE
      p_msg_erro := sirf_financeiro.add_erro(p_msg_erro, 'Nao foi possivel estornar parcela, pois esta aberta.');
    END IF;
    IF p_msg_erro IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = 'SF001';
    END IF;
  EXCEPTION WHEN SQLSTATE 'SF001' THEN
    NULL;
  END;
  ok := p_msg_erro IS NULL;
END;
$$;
