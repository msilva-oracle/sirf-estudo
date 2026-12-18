-- =============================================================================
-- 16_atendimento.sql  -  Atendimento ao contribuinte (páginas RF00220, RF00221 e RF00115)
-- Rode depois do 08_mobiliario.sql. Pode rodar de novo: só cria ou substitui.
--
-- O APEX usava PKG_CONSULTA.CONSULTA_DEBITO (220), a PKG_OPERACOES.DEBITOS (221)
-- e várias funções da PACK_SIRF para montar nome, inscrição e situação.
-- Aqui isso virou uma view e uma função, e o cálculo continua no porte da
-- PKG_OPERACOES (sirf_financeiro.debitos).
-- =============================================================================

SET search_path TO sirf, public;

-- -----------------------------------------------------------------------------
-- Um cadastro por linha, com a pessoa ligada a ele
--   Mobiliário        -> il_contribuintes.pess_id
--   Não estabelecido  -> rf_nao_estabelecido.pess_id
--   Imobiliário       -> responsável principal vigente (rf_responsaveis)
-- Equivale a PACK_SIRF.BUSCA_INSCRICAO, BUSCA_NOME, FNC_TIPO_CADASTRO e
-- FNC_SITUACAO_INSCRICAO do Oracle, num lugar só.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW sirf.vw_atendimento_cadastros AS
SELECT cu.id                                         AS cuni_id,
       coalesce(c.cotr_num_inscricao_municipal,
                cu.cuni_ref_chave_origem, cu.id::text) AS inscricao,
       CASE WHEN cu.cotr_id IS NOT NULL THEN 'Mobiliário'
            WHEN cu.nest_id IS NOT NULL THEN 'Não estabelecido'
            ELSE 'Imobiliário' END                   AS tipo,
       p.id                                          AS pess_id,
       p.pess_nom_pessoa                             AS nome,
       p.pess_nom_fantasia                           AS fantasia,
       p.pess_tip_pessoa                             AS tipo_pessoa,
       p.pess_num_cpf                                AS cpf,
       p.pess_num_cgc                                AS cnpj,
       CASE WHEN cu.cotr_id IS NOT NULL AND c.cotr_dat_encerramento IS NOT NULL THEN 'ENCERRADA'
            ELSE 'ATIVA' END                         AS situacao
  FROM sirf.rf_cadastro_unico cu
  LEFT JOIN sirf.il_contribuintes    c ON c.id = cu.cotr_id
  LEFT JOIN sirf.rf_nao_estabelecido n ON n.id = cu.nest_id
  LEFT JOIN LATERAL (SELECT r.pess_id
                       FROM sirf.rf_responsaveis r
                      WHERE r.cuni_id = cu.id AND r.resp_dat_final IS NULL
                      ORDER BY (r.resp_flg_princ = 'S') DESC, r.id
                      LIMIT 1) resp ON cu.imob_id IS NOT NULL
  LEFT JOIN sirf.rf_pessoas p ON p.id = coalesce(c.pess_id, n.pess_id, resp.pess_id);

COMMENT ON VIEW sirf.vw_atendimento_cadastros IS
  'Cadastros (mobiliário, não estabelecido, imobiliário) com a pessoa ligada. Base da pesquisa RF00220.';

-- -----------------------------------------------------------------------------
-- Ressalvas da pesquisa (coluna "Ressalva" da RF00220), com a mesma regra do APEX:
--   protesto:  parcela em aberto com número de protesto
--   suspensão: parcela em aberto cuja situação (rf_parcela_status) é de suspensão
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_atendimento_ressalvas(p_cuni_id bigint)
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT nullif(concat_ws(' · ',
           CASE WHEN EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcelas
                              WHERE unif_id = p_cuni_id AND status = 'A' AND prot_numero IS NOT NULL)
                THEN 'Há protesto' END,
           CASE WHEN EXISTS (SELECT 1
                               FROM sirf_financeiro.rf_parcelas p
                               JOIN sirf_financeiro.rf_parcela_status s ON s.id = p.past_id
                              WHERE p.unif_id = p_cuni_id AND p.status = 'A' AND s.status = 'S')
                THEN 'Há suspensão' END), '');
$$;

-- Índice para a pesquisa por exercício / tributo / aviso (campos "Lançamento" da RF00220)
CREATE INDEX IF NOT EXISTS ix_parcelas_aviso
  ON sirf_financeiro.rf_parcelas (exercicio, titr_id, num_lancamento);
