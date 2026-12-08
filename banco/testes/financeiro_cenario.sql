-- Cenário de teste do financeiro (dados FICTÍCIOS). ATENÇÃO: APAGA todas as parcelas (TRUNCATE): só em banco de teste
SET search_path TO sirf_financeiro, public;
SET timezone = 'America/Sao_Paulo';
SELECT set_config('app.usuario', 'TESTE', false);

TRUNCATE rf_parcela_abatimentos, rf_parcela_composicao_hist, rf_parcela_historicos, rf_parcela_composicao,
         rf_parcela_desconto, rf_parcelas, rf_controle_numeracoes CASCADE;
DELETE FROM rf_unificacao WHERE id IN (900001, 900002);
INSERT INTO rf_unificacao VALUES (900001, 'SIRF'), (900002, 'SIRF');

-- ISSQN fixo (titr 6, rubrica principal 6): 2 vencidas, 1 a vencer, 1 em dívida ativa
INSERT INTO rf_parcelas (id, unif_id, past_id, status, dat_status, fase, dat_fase, exercicio, titr_id, num_lancamento,
  num_parcela, dat_lancamento, vlr_lancamento, tot_parcelas, dat_vencimento, vlr_parcela, incluido_por,
  vlr_parcela_original, lanc_id, tipo_inflacao, cod_arrecadador, cod_convenio, identificacao_bancaria, cod_agencia, cod_cedente)
VALUES
 (1, 900001, 'NM', 'A', '2024-01-15', 'N', '2024-01-15', 2024, 6, 10, 1, '2024-01-15', 1000, 1, '2024-03-10', 1000, 'T', 1000, 101, 3, 1, 2824946, 555, 295, 2824946),
 (2, 900001, 'NM', 'A', '2025-01-15', 'N', '2025-01-15', 2025, 6, 11, 1, '2025-01-15',  500, 1, '2025-03-10',  500, 'T', 500, 102, 3, 1, 2824946, 556, 295, 2824946),
 (3, 900001, 'NM', 'A', '2026-12-01', 'N', '2026-12-01', 2026, 6, 12, 1, '2026-12-01',  300, 1, '2027-03-10',  300, 'T', 300, 103, 3, 1, 2824946, 557, 295, 2824946),
 (4, 900001, 'NM', 'A', '2022-01-15', 'D', '2023-01-02', 2022, 6, 13, 1, '2022-01-15',  800, 1, '2022-03-10',  800, 'T', 800, 104, 3, 1, 2824946, 558, 295, 2824946),
 (5, 900002, 'NM', 'A', '2023-01-15', 'N', '2023-01-15', 2023, 6, 14, 1, '2023-01-15',  250, 1, '2023-03-10',  250, 'T', 250, 105, 3, 1, 2824946, 559, 295, 2824946);
-- a parcela 4 está em dívida ativa: precisa da CDA
UPDATE rf_parcelas SET cda_ano = 2023, cda_numero = 77, livro = 1, cda_dat_inscricao = '2023-01-02',
       cda_principal = 800, cda_correcao = 0, cda_multa = 0, cda_juros = 0 WHERE id = 4;
INSERT INTO rf_parcela_composicao (id, rubr_id, valor, parc_id, fase, valor_original, tipo_vinculo)
VALUES (1, 6, 1000, 1, 'N', 1000, 'P'), (2, 6, 500, 2, 'N', 500, 'P'), (3, 6, 300, 3, 'N', 300, 'P'),
       (4, 6, 800, 4, 'D', 800, 'P'), (5, 6, 250, 5, 'N', 250, 'P');
