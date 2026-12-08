-- Roda depois do cenario.sql. Cada bloco mostra o resultado da operação.
SET search_path TO sirf_financeiro, public;
SELECT set_config('app.usuario', 'TESTE', false);
\echo '--- 1) parcelamento das parcelas 1 e 2 em 3x'
SELECT * FROM parcelamento(900001, '1,2,', timestamp '2026-12-07', 3, 3, 0, 'N', 'J', true);
SELECT id, lanc_id, num_parcela, dat_vencimento::date, vlr_parcela, acordo_numero, titr_id, status FROM rf_parcelas WHERE titr_id = 41 ORDER BY id;
SELECT id, acordo_lanc_id, status FROM rf_parcelas WHERE id IN (1, 2);
\echo '--- 2) débitos depois do acordo (origens somem, aparecem as parcelas do acordo)'
SELECT id, titr_id, num_parcela, vlr_parcela, vlr_total, acordo_numero, participa_acordo FROM debitos(900001, timestamp '2026-12-07') ORDER BY id;
\echo '--- 3) código de barras (bloqueto Banco do Brasil) da 1a parcela do acordo'
SELECT * FROM codigo_barras_bloqueto((SELECT min(id) FROM rf_parcelas WHERE titr_id = 41));
\echo '--- 4) baixa da 1a parcela do acordo pelo valor exato'
SELECT ok, p_msg_erro, p_pahi_id FROM baixar_parcela((SELECT min(id) FROM rf_parcelas WHERE titr_id = 41),
       (SELECT vlr_parcela FROM rf_parcelas WHERE id = (SELECT min(id) FROM rf_parcelas WHERE titr_id = 41)),
       timestamp '2026-12-07', 123);
SELECT id, status, past_id, vlr_pagamento FROM rf_parcelas WHERE titr_id = 41 ORDER BY id;
SELECT id, status, past_id, vlr_parcela FROM rf_parcelas WHERE id IN (1, 2);
\echo '--- 5) estorno da baixa'
SELECT * FROM estornar((SELECT min(id) FROM rf_parcelas WHERE titr_id = 41), timestamp '2026-12-07');
\echo '--- 6) cancelar o acordo inteiro (status CP = Parcelamento Anulado)'
SELECT * FROM cancelar((SELECT lanc_id FROM rf_parcelas WHERE titr_id = 41 LIMIT 1), NULL, 'CP');
SELECT id, status, past_id, acordo_lanc_id FROM rf_parcelas ORDER BY id;
\echo '--- 7) inscrição em dívida ativa do lançamento 102 (parcela 2)'
SELECT * FROM inscreve_da(102, 1);
SELECT id, fase, cda_ano, cda_numero, cda_principal, cda_correcao, cda_multa, cda_juros FROM rf_parcelas WHERE id = 2;
\echo '--- 8) ajuizamento da CDA'
SELECT * FROM judicia_municipal(900001, NULL, NULL, 6);
SELECT id, fase, past_id, jud_numero, jud_ano FROM rf_parcelas WHERE id IN (2, 4);
\echo '--- 9) número do TJ por CDA'
SELECT * FROM atribui_numero_tj_cda((SELECT cda_numero FROM rf_parcelas WHERE id = 2), 2026, NULL, '1234567-89.2026', 'SAO CARLOS', 'CENTRAL', '1a VARA');
\echo '--- 10) alterar vencimento, valor e número (parcela 3)'
SELECT * FROM alterar_data_vencimento(3, timestamp '2027-04-10', 'teste');
SELECT * FROM alterar_valor_parcela(3, 350, 'teste');
SELECT * FROM alterar_numero_parcela(3, 2, 'teste');
SELECT id, dat_vencimento::date, vlr_parcela, num_parcela FROM rf_parcelas WHERE id = 3;
SELECT parc_id, valor, valor_original FROM rf_parcela_composicao WHERE parc_id = 3;
\echo '--- 11) encontra parcela pelo nosso número'
SELECT * FROM encontra_parcela(1, 2824946, 557);
\echo '--- 12) protesto e erro esperado (desistência sem protesto)'
SELECT * FROM protesto(5, 'A', NULL, NULL, 'desistencia');
\echo '--- 13) erros esperados: parcelamento sem parcelas e baixa sem BDAM'
SELECT * FROM parcelamento(900001, '', timestamp '2026-12-07', 3, 3, 0, 'N', 'J', true);
SELECT ok, p_msg_erro FROM baixar_parcela(5, 100, timestamp '2026-12-07', NULL);
\echo '--- 14) unificação'
SELECT obter_unificacao() > 10075899 AS sequence_ok;
SELECT * FROM inserir_unificacao(900001, 'SIRF');
\echo '--- 15) histórico gravado'
SELECT parc_id, left(anotacoes, 70) anotacoes, incluido_por FROM rf_parcela_historicos ORDER BY id;
