-- =============================================================================
-- 15_telas_email_sms.sql  -  Telas de envio de e-mail e SMS (central de comunicação)
-- Rodar DEPOIS do 14_chatbot.sql. Pode rodar mais de uma vez.
-- =============================================================================

SET search_path TO sirf, public;

-- Modelos de texto livre, para o que é digitado na tela
INSERT INTO sirf.com_modelos (mode_codigo, mode_canal, mode_descricao, mode_assunto, mode_corpo) VALUES
  ('LIVRE', 'EMAIL', 'Texto digitado na tela de e-mail', '{{assunto}}', '{{texto}}'),
  ('LIVRE', 'SMS',   'Texto digitado na tela de SMS',    NULL,          '{{texto}}')
ON CONFLICT (mode_codigo, mode_canal) DO NOTHING;

-- -----------------------------------------------------------------------------
-- Modelos com a lista de variáveis que cada um pede ({{nome}}, {{vencimento}}...),
-- para a tela montar os campos sozinha
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW sirf.vw_com_modelos AS
SELECT m.mode_codigo     AS codigo,
       m.mode_canal      AS canal,
       m.mode_descricao  AS descricao,
       m.mode_assunto    AS assunto,
       m.mode_corpo      AS corpo,
       m.mode_wa_template AS template,
       coalesce((SELECT array_agg(v ORDER BY primeira)
                   FROM (SELECT x[1] AS v, min(ord) AS primeira
                           FROM regexp_matches(coalesce(m.mode_assunto, '') || ' ' || m.mode_corpo,
                                               '\{\{(\w+)\}\}', 'g') WITH ORDINALITY AS t(x, ord)
                          GROUP BY x[1]) vs),
                ARRAY[]::text[])  AS variaveis
  FROM sirf.com_modelos m
 WHERE m.mode_sta_ativo = 'S';

-- -----------------------------------------------------------------------------
-- Últimos envios de um canal, para a tela acompanhar a situação
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW sirf.vw_com_envios AS
SELECT n.id,
       n.noti_canal          AS canal,
       n.noti_destino        AS destino,
       n.mode_codigo         AS modelo,
       n.noti_assunto        AS assunto,
       n.noti_corpo          AS texto,
       n.noti_situacao       AS situacao,
       n.noti_entrega        AS entrega,
       n.noti_tentativas     AS tentativas,
       n.noti_erro           AS erro,
       n.noti_origem         AS origem,
       n.noti_provedor       AS provedor,
       n.noti_dat_inclusao   AS data_inclusao,
       n.noti_dat_envio      AS data_envio
  FROM sirf.com_notificacoes n;

-- Conferência
SELECT canal, codigo, variaveis FROM sirf.vw_com_modelos ORDER BY canal, codigo;
