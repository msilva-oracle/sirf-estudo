-- =============================================================================
-- 17_atendimento_carga_ficticia.sql  -  Dados FICTÍCIOS para testar o atendimento
-- Rode depois do 16_atendimento.sql. Pode rodar de novo: apaga a carga anterior
-- (tudo o que foi gravado com o usuário CARGA_FICTICIA) e cria outra igual.
--
-- Cria 30 cadastros ligados a pessoas fictícias que já existem (03_popular_rf_pessoas.sql):
--   * 20 empresas no mobiliário (3 encerradas), com ISSQN fixo e taxa de licença
--     de 2022 a 2026, parte paga, parte vencida, parte a vencer
--   * 10 pessoas físicas como não estabelecidas, com taxa de ocupação de solo
--   * casos especiais: dívida ativa, parcelamento com 1ª parcela paga, protesto,
--     bloqueio judicial e cota única
-- Os lançamentos são criados pelas próprias funções do porte da PKG_OPERACOES
-- (adiciona_lancamento, baixar_parcela, inscreve_da, parcelamento), então os
-- números, o histórico e a composição saem como no sistema de verdade.
-- =============================================================================

SET search_path TO sirf_financeiro, sirf, public;
SET timezone = 'America/Sao_Paulo';
SELECT set_config('app.usuario', 'CARGA_FICTICIA', false);

DO $$
DECLARE
  c_usuario CONSTANT text := 'CARGA_FICTICIA';
  v_cunis   bigint[];
  v_parcs   numeric[];
  v_pess    record;
  v_cuni    bigint;
  v_i       integer := 0;
  v_ano     integer;
  v_valor   numeric;
  v_lanc    record;
  v_res     record;
  v_parc    record;
  v_ids     text;
  v_rubr    sirf_financeiro.row_rubrica;
  v_hoje    date := current_date;

  -- Cria um lançamento com uma rubrica principal e devolve o lanc_id
  -- (funções aninhadas não existem em PL/pgSQL; o bloco abaixo é repetido por chamada)
BEGIN
  -- ---------------------------------------------------------------------------
  -- 1) Apaga a carga anterior
  -- ---------------------------------------------------------------------------
  SELECT array_agg(id) INTO v_cunis
    FROM sirf.rf_cadastro_unico WHERE cuni_nom_usuario_inclusao = c_usuario;

  IF v_cunis IS NOT NULL THEN
    SELECT array_agg(id) INTO v_parcs FROM sirf_financeiro.rf_parcelas WHERE unif_id = ANY (v_cunis);
    DELETE FROM sirf_financeiro.rf_parcela_abatimentos    WHERE parc_id = ANY (v_parcs);
    DELETE FROM sirf_financeiro.rf_parcela_composicao_hist WHERE parc_id = ANY (v_parcs);
    DELETE FROM sirf_financeiro.rf_parcela_historicos     WHERE parc_id = ANY (v_parcs) OR unif_id = ANY (v_cunis);
    DELETE FROM sirf_financeiro.rf_parcela_desconto       WHERE parc_id = ANY (v_parcs);
    DELETE FROM sirf_financeiro.rf_parcela_composicao     WHERE parc_id = ANY (v_parcs);
    DELETE FROM sirf_financeiro.rf_parcelas               WHERE id = ANY (v_parcs);
    DELETE FROM sirf.rf_responsaveis      WHERE cuni_id = ANY (v_cunis);
    DELETE FROM sirf.rf_cadastro_unico    WHERE id = ANY (v_cunis);
    DELETE FROM sirf.il_contribuintes     WHERE id = ANY (v_cunis);
    DELETE FROM sirf.rf_nao_estabelecido  WHERE id = ANY (v_cunis);
    DELETE FROM sirf_financeiro.rf_unificacao WHERE id = ANY (v_cunis);
    RAISE NOTICE 'Carga anterior apagada: % cadastros.', array_length(v_cunis, 1);
  END IF;

  -- ---------------------------------------------------------------------------
  -- 2) Cadastros: 20 empresas (mobiliário) e 10 pessoas físicas (não estabelecido)
  -- ---------------------------------------------------------------------------
  FOR v_pess IN
    (SELECT p.id, 'J' AS tipo
       FROM sirf.rf_pessoas p
      WHERE p.pess_tip_pessoa = 'J' AND p.pess_num_cgc IS NOT NULL AND p.sta_ativo = 'S'
        AND NOT EXISTS (SELECT 1 FROM sirf.il_contribuintes c WHERE c.pess_id = p.id)
      ORDER BY p.id LIMIT 20)
    UNION ALL
    (SELECT p.id, 'F'
       FROM sirf.rf_pessoas p
      WHERE p.pess_tip_pessoa = 'F' AND p.pess_num_cpf IS NOT NULL AND p.sta_ativo = 'S'
        AND NOT EXISTS (SELECT 1 FROM sirf.rf_nao_estabelecido n WHERE n.pess_id = p.id)
      ORDER BY p.id LIMIT 10)
  LOOP
    v_i := v_i + 1;
    v_cuni := sirf_financeiro.obter_unificacao();
    SELECT * INTO v_res FROM sirf_financeiro.inserir_unificacao(v_cuni, 'SIRF');

    IF v_pess.tipo = 'J' THEN
      INSERT INTO sirf.rf_cadastro_unico (id, cotr_id, cuni_nom_usuario_inclusao)
      VALUES (v_cuni, v_cuni, c_usuario);
      INSERT INTO sirf.il_contribuintes
        (id, cuni_id, pess_id, cotr_num_inscricao_municipal, cotr_tip_contribuinte, cotr_tip_tributacao,
         cotr_sta_estabelecido, cotr_dat_abertura, cotr_dat_encerramento, incluido_por)
      VALUES
        (v_cuni, v_cuni, v_pess.id, lpad(nextval('sirf.inscricao_mobiliaria_seq')::text, 7, '0'), 1, 1, 'S',
         make_date(2010 + v_i % 10, 1 + v_i % 12, 1),
         CASE WHEN v_i IN (7, 14, 19) THEN make_date(2025, 6, 30) END, c_usuario);
      -- Endereço do estabelecimento (tipo E = digitado), usado no extrato RF0022103
      INSERT INTO sirf.rf_contribuintes_locais
        (cotr_id, colo_tip_local, colo_dat_inicio, colo_des_endereco, colo_num_endereco,
         colo_nom_bairro, colo_nom_cidade, colo_cod_uf, colo_num_cep_usuario)
      VALUES
        (v_cuni, 'E', make_date(2010 + v_i % 10, 1 + v_i % 12, 1),
         (ARRAY['Rua das Flores', 'Avenida Brasil', 'Rua XV de Novembro', 'Rua Sete de Setembro', 'Avenida das Nações'])[1 + v_i % 5],
         (100 + v_i * 17)::text,
         (ARRAY['Centro', 'Vila Nova', 'Jardim Paraíso', 'Vila Prado'])[1 + v_i % 4],
         'Cidade Modelo', 'SP', '13560' || lpad((v_i * 7)::text, 3, '0'));
    ELSE
      INSERT INTO sirf.rf_cadastro_unico (id, nest_id, cuni_nom_usuario_inclusao)
      VALUES (v_cuni, v_cuni, c_usuario);
      INSERT INTO sirf.rf_nao_estabelecido (id, cuni_id, pess_id, nest_des_base, incluido_por)
      VALUES (v_cuni, v_cuni, v_pess.id, 'Ambulante - carga fictícia', c_usuario);
    END IF;

    -- -------------------------------------------------------------------------
    -- 3) Lançamentos
    -- -------------------------------------------------------------------------
    FOR v_ano IN 2022 .. 2026 LOOP
      IF v_pess.tipo = 'J' THEN
        -- ISSQN fixo (tributo 6, rubrica 6): 4 parcelas, vencimento a partir de 10/03
        v_valor := 480 + (v_i * 37) % 400;
        SELECT * INTO v_rubr FROM (SELECT 6::numeric, 6::numeric, resumido::varchar(100), v_valor, 'N'::varchar(1), 'P'::varchar(1)
                                     FROM sirf_financeiro.rf_rubricas WHERE id = 6) x;
        SELECT * INTO v_lanc FROM sirf_financeiro.adiciona_lancamento(
          v_cuni::numeric, 6, 'N', 'N', NULL, make_date(v_ano, 1, 15)::timestamp, make_date(v_ano, 3, 10)::timestamp,
          4, 0, round(v_valor / 4, 2), v_valor, 0, false, false,
          -- cota única com 10% de desconto só no lançamento do ano corrente de algumas empresas
          CASE WHEN v_ano = 2026 AND v_i % 4 = 0 THEN 10 END, NULL, NULL,
          CASE WHEN v_ano = 2026 AND v_i % 4 = 0 THEN make_date(2026, 3, 10)::timestamp END, NULL, NULL,
          NULL, ARRAY[v_rubr], v_ano);
        IF NOT v_lanc.ok THEN RAISE EXCEPTION 'ISSQN %/%: %', v_cuni, v_ano, v_lanc.p_msg_erro; END IF;

        -- Taxa de licença (tributo 5, rubrica 6017): parcela única em 30/04
        v_valor := 150 + (v_i * 11) % 90;
        SELECT * INTO v_rubr FROM (SELECT 6017::numeric, 6017::numeric, resumido::varchar(100), v_valor, 'N'::varchar(1), 'P'::varchar(1)
                                     FROM sirf_financeiro.rf_rubricas WHERE id = 6017) x;
        SELECT * INTO v_lanc FROM sirf_financeiro.adiciona_lancamento(
          v_cuni::numeric, 5, 'N', 'N', NULL, make_date(v_ano, 1, 15)::timestamp, make_date(v_ano, 4, 30)::timestamp,
          1, 0, v_valor, v_valor, 0, false, false, NULL, NULL, NULL, NULL, NULL, NULL, NULL, ARRAY[v_rubr], v_ano);
        IF NOT v_lanc.ok THEN RAISE EXCEPTION 'Taxa %/%: %', v_cuni, v_ano, v_lanc.p_msg_erro; END IF;
      ELSIF v_ano >= 2024 THEN
        -- Não estabelecido: taxa de ocupação de solo (tributo 10, rubrica 8025), 2 parcelas
        v_valor := 220 + (v_i * 19) % 150;
        SELECT * INTO v_rubr FROM (SELECT 8025::numeric, 8025::numeric, resumido::varchar(100), v_valor, 'N'::varchar(1), 'P'::varchar(1)
                                     FROM sirf_financeiro.rf_rubricas WHERE id = 8025) x;
        SELECT * INTO v_lanc FROM sirf_financeiro.adiciona_lancamento(
          v_cuni::numeric, 10, 'N', 'N', NULL, make_date(v_ano, 2, 1)::timestamp, make_date(v_ano, 5, 15)::timestamp,
          2, 0, round(v_valor / 2, 2), v_valor, 0, false, false, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
          ARRAY[v_rubr], v_ano);
        IF NOT v_lanc.ok THEN RAISE EXCEPTION 'Ocupação %/%: %', v_cuni, v_ano, v_lanc.p_msg_erro; END IF;
      END IF;
    END LOOP;

    -- -------------------------------------------------------------------------
    -- 4) Pagamentos em dia: tudo de 2022 e 2023 das empresas pares; 2024 só da taxa;
    --    não estabelecidos ímpares pagaram 2024. Pago no vencimento, pelo valor da parcela.
    -- -------------------------------------------------------------------------
    FOR v_parc IN
      SELECT p.id, p.vlr_parcela, p.dat_vencimento
        FROM sirf_financeiro.rf_parcelas p
       WHERE p.unif_id = v_cuni AND p.status = 'A' AND p.sta_cota_unica = 'N'
         AND ((v_pess.tipo = 'J' AND v_i % 2 = 0 AND p.exercicio IN (2022, 2023))
           OR (v_pess.tipo = 'J' AND p.exercicio = 2024 AND p.titr_id = 5)
           OR (v_pess.tipo = 'F' AND v_i % 2 = 1 AND p.exercicio = 2024))
       ORDER BY p.id
    LOOP
      SELECT * INTO v_res FROM sirf_financeiro.baixar_parcela(v_parc.id, v_parc.vlr_parcela, v_parc.dat_vencimento,
                                                              9000 + v_i);
      IF NOT v_res.ok THEN RAISE EXCEPTION 'Baixa da parcela %: %', v_parc.id, v_res.p_msg_erro; END IF;
    END LOOP;

    -- -------------------------------------------------------------------------
    -- 5) Dívida ativa: ISSQN de 2022 das empresas ímpares (não pagas)
    -- -------------------------------------------------------------------------
    IF v_pess.tipo = 'J' AND v_i % 2 = 1 THEN
      FOR v_parc IN
        SELECT DISTINCT lanc_id FROM sirf_financeiro.rf_parcelas
         WHERE unif_id = v_cuni AND exercicio = 2022 AND titr_id = 6 AND status = 'A'
      LOOP
        SELECT * INTO v_res FROM sirf_financeiro.inscreve_da(v_parc.lanc_id, 1);
        IF NOT v_res.ok THEN RAISE EXCEPTION 'Dívida ativa %: %', v_parc.lanc_id, v_res.p_msg_erro; END IF;
      END LOOP;
    END IF;

    -- -------------------------------------------------------------------------
    -- 6) Parcelamento: empresas 3, 9 e 15 parcelam o ISSQN de 2023 em 6 vezes
    --    e pagam a 1ª parcela do acordo
    -- -------------------------------------------------------------------------
    IF v_pess.tipo = 'J' AND v_i IN (3, 9, 15) THEN
      SELECT string_agg(id::text, ',' ORDER BY id) || ',' INTO v_ids
        FROM sirf_financeiro.rf_parcelas
       WHERE unif_id = v_cuni AND exercicio = 2023 AND titr_id = 6 AND status = 'A' AND sta_cota_unica = 'N';
      SELECT * INTO v_res FROM sirf_financeiro.parcelamento(v_cuni::numeric, v_ids, (v_hoje - 60)::timestamp,
                                                            6, 6, 0, 'N', 'J', true);
      IF NOT v_res.ok THEN RAISE EXCEPTION 'Parcelamento %: %', v_cuni, v_res.p_msg_erro; END IF;
      SELECT id, vlr_parcela, dat_vencimento INTO v_parc
        FROM sirf_financeiro.rf_parcelas
       WHERE lanc_id = v_res.p_acordo_lanc_id AND num_parcela = 1;
      SELECT * INTO v_res FROM sirf_financeiro.baixar_parcela(v_parc.id, v_parc.vlr_parcela, v_parc.dat_vencimento,
                                                              9500 + v_i);
      IF NOT v_res.ok THEN RAISE EXCEPTION 'Baixa do acordo %: %', v_cuni, v_res.p_msg_erro; END IF;
    END IF;

    -- -------------------------------------------------------------------------
    -- 7) Ressalvas: protesto (empresa 5) e bloqueio judicial (empresa 11)
    -- -------------------------------------------------------------------------
    IF v_pess.tipo = 'J' AND v_i = 5 THEN
      UPDATE sirf_financeiro.rf_parcelas
         SET prot_numero = '1234', prot_ano = '2025', prot_dat_protesto = '2025-08-01', prot_local = '1º Tabelião'
       WHERE unif_id = v_cuni AND fase = 'D' AND status = 'A';
    ELSIF v_pess.tipo = 'J' AND v_i = 11 THEN
      UPDATE sirf_financeiro.rf_parcelas SET past_id = 'B'
       WHERE unif_id = v_cuni AND exercicio = 2024 AND titr_id = 6 AND status = 'A';
    END IF;
  END LOOP;

  RAISE NOTICE 'Carga fictícia criada: % cadastros.', v_i;
END;
$$;

-- Conferência rápida
SELECT a.tipo, count(*) AS cadastros,
       count(*) FILTER (WHERE sirf.fn_atendimento_ressalvas(a.cuni_id) IS NOT NULL) AS com_ressalva
  FROM sirf.vw_atendimento_cadastros a
  JOIN sirf.rf_cadastro_unico cu ON cu.id = a.cuni_id AND cu.cuni_nom_usuario_inclusao = 'CARGA_FICTICIA'
 GROUP BY a.tipo ORDER BY a.tipo;
