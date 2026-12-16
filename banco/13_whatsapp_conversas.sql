-- =============================================================================
-- 13_whatsapp_conversas.sql  -  Tela de conversas do WhatsApp (central de comunicação)
-- Rodar DEPOIS do 12_whatsapp_webhook.sql. Pode rodar mais de uma vez.
--
-- Junta num lugar só o que enviamos (com_notificacoes) e o que recebemos
-- (com_mensagens_recebidas), para a tela mostrar a conversa como no celular.
-- =============================================================================

SET search_path TO sirf, public;

-- Modelo para o texto digitado na tela (texto livre: só vale dentro da janela de 24 h)
INSERT INTO sirf.com_modelos (mode_codigo, mode_canal, mode_descricao, mode_assunto, mode_corpo)
VALUES ('LIVRE', 'WHATSAPP', 'Texto digitado na tela de conversas (só dentro da janela de 24 h)', NULL, '{{texto}}')
ON CONFLICT (mode_codigo, mode_canal) DO NOTHING;

-- -----------------------------------------------------------------------------
-- Todas as mensagens de WhatsApp, enviadas e recebidas, numa linha do tempo
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW sirf.vw_com_whatsapp_mensagens AS
SELECT 'ENVIADA'::varchar        AS direcao,
       n.id,
       n.noti_destino            AS telefone,
       NULL::varchar             AS nome,
       n.noti_corpo              AS texto,
       n.mode_codigo             AS modelo,
       n.noti_dat_inclusao       AS data,
       n.noti_situacao           AS situacao,   -- PENDENTE, ENVIANDO, ENVIADA, ERRO
       n.noti_entrega            AS entrega,    -- sent, delivered, read, failed
       n.noti_erro               AS erro,
       n.noti_origem             AS origem
  FROM sirf.com_notificacoes n
 WHERE n.noti_canal = 'WHATSAPP'
UNION ALL
SELECT 'RECEBIDA',
       r.id,
       r.rece_remetente,
       r.rece_nome,
       coalesce(r.rece_texto, '[' || r.rece_tipo || ']'),   -- áudio, imagem...: mostra o tipo
       NULL,
       r.rece_dat_mensagem,
       r.rece_situacao,                                       -- NOVA, RESPONDIDA, IGNORADA
       NULL,
       NULL,
       NULL
  FROM sirf.com_mensagens_recebidas r
 WHERE r.rece_canal = 'WHATSAPP';

-- -----------------------------------------------------------------------------
-- Uma linha por telefone: a lista de conversas da tela.
-- janela_aberta = a pessoa mandou mensagem nas últimas 24 h (pode receber texto livre).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW sirf.vw_com_whatsapp_conversas AS
SELECT m.telefone,
       (SELECT r.rece_nome
          FROM sirf.com_mensagens_recebidas r
         WHERE r.rece_remetente = m.telefone AND r.rece_nome IS NOT NULL
         ORDER BY r.rece_dat_mensagem DESC LIMIT 1)                                   AS nome,
       max(m.data)                                                                     AS ultima_data,
       (array_agg(m.texto ORDER BY m.data DESC))[1]                                    AS ultima_mensagem,
       (array_agg(m.direcao ORDER BY m.data DESC))[1]                                  AS ultima_direcao,
       count(*) FILTER (WHERE m.direcao = 'RECEBIDA' AND m.situacao = 'NOVA')          AS nao_respondidas,
       max(m.data) FILTER (WHERE m.direcao = 'RECEBIDA') + interval '24 hours'         AS janela_ate,
       coalesce(max(m.data) FILTER (WHERE m.direcao = 'RECEBIDA') > now() - interval '24 hours', false)
                                                                                       AS janela_aberta
  FROM sirf.vw_com_whatsapp_mensagens m
 GROUP BY m.telefone;

-- -----------------------------------------------------------------------------
-- Respondeu? As mensagens novas daquele telefone passam a RESPONDIDA.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_com_marcar_respondidas(p_telefone varchar)
RETURNS int
LANGUAGE sql
AS $$
  WITH marcadas AS (
    UPDATE sirf.com_mensagens_recebidas
       SET rece_situacao = 'RESPONDIDA'
     WHERE rece_remetente = regexp_replace(p_telefone, '\D', '', 'g') AND rece_situacao = 'NOVA'
    RETURNING 1)
  SELECT count(*)::int FROM marcadas
$$;

-- Conferência
SELECT telefone, nome, ultima_mensagem, nao_respondidas, janela_aberta FROM sirf.vw_com_whatsapp_conversas;
