-- =============================================================================
-- 14_chatbot.sql  -  Chatbot do WhatsApp (atendente virtual) com passagem para atendente humano
-- Rodar DEPOIS do 13_whatsapp_conversas.sql. Pode rodar mais de uma vez.
--
-- Fluxo:
--   mensagem chega (webhook) -> serviço Node avisa a API -> robô decide:
--     * RESPONDIDA   : o assistente de IA respondeu (mensagem fica RESPONDIDA)
--     * ENCAMINHADA  : o robô não pode/sabe responder; avisa a pessoa e a mensagem continua NOVA
--                      (aparece com o contador verde na tela de conversas, para um atendente)
--     * HUMANO       : um atendente respondeu pela tela há pouco; o robô fica quieto
--     * SUBSTITUIDA  : chegou outra mensagem logo depois; o robô responde só a mais nova
--     * PROCESSANDO  : o robô está trabalhando nela (evita responder duas vezes)
-- =============================================================================

SET search_path TO sirf, public;

ALTER TABLE sirf.com_mensagens_recebidas
  ADD COLUMN IF NOT EXISTS rece_bot_situacao  varchar(15),
  ADD COLUMN IF NOT EXISTS rece_bot_dat       timestamptz;

-- O robô "pega" a mensagem uma vez só, mesmo que seja chamado duas vezes
CREATE OR REPLACE FUNCTION sirf.fn_com_bot_reservar(p_id bigint)
RETURNS TABLE (id bigint, remetente varchar, tipo varchar, texto text, data timestamptz)
LANGUAGE sql
AS $$
  UPDATE sirf.com_mensagens_recebidas r
     SET rece_bot_situacao = 'PROCESSANDO', rece_bot_dat = now()
   WHERE r.id = p_id
     AND r.rece_bot_situacao IS NULL
     AND r.rece_situacao = 'NOVA'
  RETURNING r.id, r.rece_remetente, r.rece_tipo, r.rece_texto, r.rece_dat_mensagem
$$;

CREATE OR REPLACE FUNCTION sirf.fn_com_bot_concluir(p_id bigint, p_situacao varchar)
RETURNS void
LANGUAGE sql
AS $$
  UPDATE sirf.com_mensagens_recebidas
     SET rece_bot_situacao = p_situacao, rece_bot_dat = now()
   WHERE id = p_id
$$;

-- A view de mensagens passa a mostrar o que o robô fez com cada mensagem recebida
CREATE OR REPLACE VIEW sirf.vw_com_whatsapp_mensagens AS
SELECT 'ENVIADA'::varchar        AS direcao,
       n.id,
       n.noti_destino            AS telefone,
       NULL::varchar             AS nome,
       n.noti_corpo              AS texto,
       n.mode_codigo             AS modelo,
       n.noti_dat_inclusao       AS data,
       n.noti_situacao           AS situacao,
       n.noti_entrega            AS entrega,
       n.noti_erro               AS erro,
       n.noti_origem             AS origem
  FROM sirf.com_notificacoes n
 WHERE n.noti_canal = 'WHATSAPP'
UNION ALL
SELECT 'RECEBIDA',
       r.id,
       r.rece_remetente,
       r.rece_nome,
       coalesce(r.rece_texto, '[' || r.rece_tipo || ']'),
       NULL,
       r.rece_dat_mensagem,
       r.rece_situacao,
       NULL,
       NULL,
       r.rece_bot_situacao::varchar(50)   -- na recebida, "origem" mostra o que o robô fez
  FROM sirf.com_mensagens_recebidas r
 WHERE r.rece_canal = 'WHATSAPP';

SELECT 'chatbot pronto' AS situacao;
