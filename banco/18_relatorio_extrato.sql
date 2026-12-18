-- =============================================================================
-- 18_relatorio_extrato.sql  -  Funções do relatório RF0022103 (extrato de débitos, Jasper)
--
-- No Oracle o .jrxml chamava PACK_SIRF.BUSCA_INSCRICAO, FNC_TIPO_CADASTRO,
-- FNC_NOME_LANCAMENTO, fnc_situacao_extrato, fnc_status_extrato... e repetia
-- o mesmo filtro em 4 consultas (débitos, totais, suspensos, contagem).
-- Aqui a regra fica em 3 funções e o relatório só faz SELECT * FROM delas:
--   sirf.fn_extrato_cabecalho  -> dados cadastrais (1 linha)
--   sirf.fn_extrato_debitos    -> posição analítica, 1 linha por lançamento
--   sirf.fn_extrato_suspensos  -> lançamentos suspensos / bloqueio judicial
-- Os totais do relatório somam as mesmas funções, então batem com as linhas.
--
-- Rode depois do 16_atendimento.sql. Pode rodar de novo (CREATE OR REPLACE).
-- =============================================================================

-- Uma linha por parcela, já com a marca de suspensa e o filtro das parcelas escolhidas.
-- Suspensa = status 'S' na parcela ou situação (past_id) do tipo suspensão (B, SS...).
CREATE OR REPLACE FUNCTION sirf.fn_extrato_parcelas(
  p_cuni_id bigint, p_data date, p_parcelas text DEFAULT NULL)
RETURNS TABLE (
  parc_id bigint, exercicio numeric, titr_id numeric, des_tributo text, num_lancamento numeric,
  fase text, cda text, processo text, acordo_numero numeric, acordo_lanc_id numeric,
  sta_cota_unica text, suspensa boolean, des_situacao text,
  vlr_parcela numeric, vlr_correcao numeric, vlr_multa numeric, vlr_juros numeric,
  vlr_honorarios numeric, vlr_total numeric)
LANGUAGE sql STABLE AS $$
  SELECT d.id::bigint, d.exercicio, d.titr_id, d.des_tributo, d.num_lancamento,
         d.fase,
         CASE WHEN d.cda_numero IS NOT NULL THEN d.cda_numero || '/' || d.cda_ano END,
         CASE WHEN d.jud_numero IS NOT NULL THEN d.jud_numero || '/' || d.jud_ano END,
         d.acordo_numero, d.acordo_lanc_id, d.sta_cota_unica,
         (d.status = 'S' OR s.status = 'S'),
         s.descricao,
         coalesce(d.vlr_parcela, 0), coalesce(d.vlr_correcao, 0), coalesce(d.vlr_multa, 0),
         coalesce(d.vlr_juros, 0), coalesce(d.vlr_honorarios, 0), coalesce(d.vlr_total, 0)
    FROM sirf_financeiro.debitos(p_cuni_id, p_data::timestamp) d
    LEFT JOIN sirf_financeiro.rf_parcela_status s ON s.id = d.past_id
   WHERE p_parcelas IS NULL
      OR d.id::bigint = ANY (string_to_array(p_parcelas, ',')::bigint[]);
$$;

-- Posição analítica de lançamentos (subDataset "debitos" do RF0022103)
CREATE OR REPLACE FUNCTION sirf.fn_extrato_debitos(
  p_cuni_id bigint, p_data date, p_parcelas text DEFAULT NULL)
RETURNS TABLE (
  exercicio numeric, tipo numeric, tributo text, lanc_num_lancto numeric,
  num_proc_adm text, situacao text, status text,
  principal numeric, correcao numeric, multa numeric, juros numeric, honorarios numeric, total numeric)
LANGUAGE sql STABLE AS $$
  SELECT p.exercicio, p.titr_id,
         upper(p.des_tributo) || CASE WHEN max(p.acordo_numero) IS NOT NULL
                                      THEN ' - ACORDO ' || max(p.acordo_numero) ELSE '' END,
         p.num_lancamento,
         max(p.cda),                                   -- coluna "CDA/Ano"
         max(p.processo),                              -- coluna "Feito/Ano" (execução fiscal)
         CASE max(CASE p.fase WHEN 'E' THEN 2 WHEN 'D' THEN 1 ELSE 0 END)
              WHEN 2 THEN 'EXECUÇÃO FISCAL' WHEN 1 THEN 'DÍVIDA ATIVA' ELSE 'NORMAL' END,
         sum(p.vlr_parcela), sum(p.vlr_correcao), sum(p.vlr_multa),
         sum(p.vlr_juros), sum(p.vlr_honorarios), sum(p.vlr_total)
    FROM sirf.fn_extrato_parcelas(p_cuni_id, p_data, p_parcelas) p
   WHERE p.titr_id NOT IN (50, 200, 162, 252, 43, 17)   -- tributos que o extrato não mostra (como no Oracle)
     AND p.vlr_parcela > 0
     AND p.sta_cota_unica = 'N'
     AND NOT p.suspensa
     -- parcela que entrou num acordo sai daqui: quem aparece é o parcelamento (tributo 41)
     AND (p.acordo_lanc_id IS NULL OR p.titr_id = 41)
     AND p.vlr_total > 0
   GROUP BY p.exercicio, p.titr_id, p.des_tributo, p.num_lancamento
   ORDER BY p.exercicio, p.titr_id, p.num_lancamento;
$$;

-- Lançamentos suspensos / bloqueio judicial (subDataset "Suspensos")
-- A parte de sentença judicial do Oracle (PKG_SENTENCA_JUDICIAL) ainda não foi portada.
CREATE OR REPLACE FUNCTION sirf.fn_extrato_suspensos(
  p_cuni_id bigint, p_data date, p_parcelas text DEFAULT NULL)
RETURNS TABLE (
  exercicio numeric, tipo numeric, tributo text, lanc_num_lancto numeric, situacao_aviso text,
  principal numeric, correcao numeric, multa numeric, juros numeric, honorarios numeric, total numeric)
LANGUAGE sql STABLE AS $$
  SELECT p.exercicio, p.titr_id, upper(p.des_tributo), p.num_lancamento,
         upper(string_agg(DISTINCT p.des_situacao, ' / ')),
         sum(p.vlr_parcela), sum(p.vlr_correcao), sum(p.vlr_multa),
         sum(p.vlr_juros), sum(p.vlr_honorarios), sum(p.vlr_total)
    FROM sirf.fn_extrato_parcelas(p_cuni_id, p_data, p_parcelas) p
   WHERE p.titr_id NOT IN (200, 162, 252, 17)
     AND p.sta_cota_unica = 'N'
     AND p.suspensa
     AND (p.acordo_lanc_id IS NULL OR p.titr_id = 41)
   GROUP BY p.exercicio, p.titr_id, p.des_tributo, p.num_lancamento
   ORDER BY p.exercicio, p.titr_id, p.num_lancamento;
$$;

-- CPF/CNPJ formatado; com LGPD = 'S' o CPF sai mascarado (***.456.789-**)
CREATE OR REPLACE FUNCTION sirf.fn_extrato_documento(p_cpf text, p_cnpj text, p_lgpd text DEFAULT 'N')
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
           WHEN p_cnpj IS NOT NULL AND length(p_cnpj) = 14 THEN
             'CNPJ ' || substr(p_cnpj, 1, 2) || '.' || substr(p_cnpj, 3, 3) || '.' || substr(p_cnpj, 6, 3)
                     || '/' || substr(p_cnpj, 9, 4) || '-' || substr(p_cnpj, 13, 2)
           WHEN p_cpf IS NOT NULL AND length(p_cpf) = 11 AND upper(coalesce(p_lgpd, 'N')) = 'S' THEN
             'CPF ***.' || substr(p_cpf, 4, 3) || '.' || substr(p_cpf, 7, 3) || '-**'
           WHEN p_cpf IS NOT NULL AND length(p_cpf) = 11 THEN
             'CPF ' || substr(p_cpf, 1, 3) || '.' || substr(p_cpf, 4, 3) || '.' || substr(p_cpf, 7, 3)
                    || '-' || substr(p_cpf, 10, 2)
           ELSE coalesce(p_cnpj, p_cpf)
         END;
$$;

-- Endereço de um local do contribuinte (C = correspondência, E/I/L/S = estabelecimento)
CREATE OR REPLACE FUNCTION sirf.fn_extrato_endereco(p_cotr_id bigint, p_tipos text[])
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT upper(concat_ws(' - ',
           concat_ws(', ', l.colo_des_endereco, l.colo_num_endereco)
             || CASE WHEN l.colo_com_endereco IS NOT NULL THEN ' ' || l.colo_com_endereco ELSE '' END,
           l.colo_nom_bairro,
           concat_ws('/', l.colo_nom_cidade, l.colo_cod_uf),
           CASE WHEN l.colo_num_cep_usuario IS NOT NULL
                THEN 'CEP ' || substr(l.colo_num_cep_usuario, 1, 5) || '-' || substr(l.colo_num_cep_usuario, 6, 3) END))
    FROM sirf.rf_contribuintes_locais l
   WHERE l.cotr_id = p_cotr_id
     AND l.colo_tip_local = ANY (p_tipos)
     AND l.colo_dat_mudanca IS NULL
   ORDER BY array_position(p_tipos, l.colo_tip_local::text)
   LIMIT 1;
$$;

-- Dados cadastrais (consulta principal do RF0022103)
CREATE OR REPLACE FUNCTION sirf.fn_extrato_cabecalho(
  p_cuni_id bigint, p_data date, p_lgpd text DEFAULT 'N', p_parcelas text DEFAULT NULL)
RETURNS TABLE (
  inscricao text, tipo_inscricao text, dat_abertura text, dat_encerramento text,
  proprietario text, nome_fantasia text, cpf_cnpj text, endereco_local text, correspondencia text,
  atividade text, ressalvas text, total_deb bigint, total_susp bigint)
LANGUAGE sql STABLE AS $$
  SELECT v.inscricao,
         CASE v.tipo WHEN 'Mobiliário' THEN 'Mobiliária' WHEN 'Imobiliário' THEN 'Imobiliária'
                     ELSE v.tipo END,
         to_char(c.cotr_dat_abertura, 'DD/MM/YYYY'),
         to_char(c.cotr_dat_encerramento, 'DD/MM/YYYY'),
         upper(v.nome),
         CASE WHEN v.fantasia IS DISTINCT FROM v.nome THEN upper(v.fantasia) END,
         sirf.fn_extrato_documento(v.cpf, v.cnpj, p_lgpd),
         sirf.fn_extrato_endereco(c.id, ARRAY['E', 'I', 'L', 'S']),
         sirf.fn_extrato_endereco(c.id, ARRAY['C']),
         (SELECT upper(a.ativ_cod_atividade || ' - ' || a.ativ_des_atividade)
            FROM sirf.il_contribuintes_x_atividades ca
            JOIN sirf.il_atividades a ON a.id = coalesce(ca.ativ_id, ca.cnae_id)
           WHERE ca.cotr_id = c.id AND ca.ativ_sta_principal = 'S' AND ca.coat_dat_final IS NULL
           LIMIT 1),
         sirf.fn_atendimento_ressalvas(v.cuni_id),
         (SELECT count(*) FROM sirf.fn_extrato_debitos(p_cuni_id, p_data, p_parcelas)),
         (SELECT count(*) FROM sirf.fn_extrato_suspensos(p_cuni_id, p_data, p_parcelas))
    FROM sirf.vw_atendimento_cadastros v
    JOIN sirf.rf_cadastro_unico cu ON cu.id = v.cuni_id
    LEFT JOIN sirf.il_contribuintes c ON c.id = cu.cotr_id
   WHERE v.cuni_id = p_cuni_id;
$$;
