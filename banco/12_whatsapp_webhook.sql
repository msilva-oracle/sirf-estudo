-- =============================================================================
-- 12_whatsapp_webhook.sql  -  Central de comunicação: RECEBER pelo WhatsApp (webhook da Meta)
-- Rodar DEPOIS do 11_whatsapp.sql. Pode rodar mais de uma vez.
--
-- A Meta chama o serviço Node (POST /webhooks/whatsapp) em dois casos:
--   1. alguém mandou mensagem para o nosso número  -> sirf.fn_com_registrar_recebida(...)
--   2. mudou a situação de uma mensagem que NÓS enviamos (enviada, entregue, lida, falhou)
--                                                  -> sirf.fn_com_registrar_entrega(...)
-- A Meta pode repetir o mesmo aviso: as duas funções ignoram repetições (idempotentes).
-- =============================================================================

SET search_path TO sirf, public;

-- -----------------------------------------------------------------------------
-- Confirmação de entrega das mensagens que enviamos
--   noti_situacao continua dizendo se o SIRF conseguiu entregar ao provedor (ENVIADA);
--   noti_entrega diz o que aconteceu depois, no celular da pessoa.
-- -----------------------------------------------------------------------------
ALTER TABLE sirf.com_notificacoes
  ADD COLUMN IF NOT EXISTS noti_entrega       varchar(10),   -- sent, delivered, read, failed
  ADD COLUMN IF NOT EXISTS noti_dat_entrega   timestamptz,
  ADD COLUMN IF NOT EXISTS noti_dat_leitura   timestamptz;

CREATE INDEX IF NOT EXISTS ix_com_notif_id_externo ON sirf.com_notificacoes (noti_id_externo);

-- -----------------------------------------------------------------------------
-- Mensagens recebidas (o contribuinte falando com a prefeitura)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sirf.com_mensagens_recebidas (
  id                   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  rece_canal           varchar(10)   NOT NULL DEFAULT 'WHATSAPP',
  rece_id_externo      varchar(200)  NOT NULL,   -- id da mensagem na Meta (wamid...)
  rece_remetente       varchar(30)   NOT NULL,   -- telefone de quem mandou (wa_id)
  rece_nome            varchar(200),             -- nome do perfil no WhatsApp
  rece_tipo            varchar(20)   NOT NULL,   -- text, image, audio, button, interactive...
  rece_texto           text,                     -- texto, quando houver
  rece_dat_mensagem    timestamptz   NOT NULL,   -- quando a pessoa mandou
  rece_dat_recebimento timestamptz   NOT NULL DEFAULT now(),
  rece_situacao        varchar(12)   NOT NULL DEFAULT 'NOVA',
  pess_id              bigint,                   -- pessoa do cadastro, quando identificada
  rece_payload         jsonb,                    -- o que a Meta mandou, para auditoria
  CONSTRAINT ck_com_rece_situacao CHECK (rece_situacao IN ('NOVA', 'RESPONDIDA', 'IGNORADA'))
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_com_rece_id_externo ON sirf.com_mensagens_recebidas (rece_id_externo);
CREATE INDEX IF NOT EXISTS ix_com_rece_remetente ON sirf.com_mensagens_recebidas (rece_remetente, rece_dat_mensagem);
CREATE INDEX IF NOT EXISTS ix_com_rece_novas ON sirf.com_mensagens_recebidas (rece_dat_recebimento)
  WHERE rece_situacao = 'NOVA';

-- -----------------------------------------------------------------------------
-- Registrar mensagem recebida. Devolve o id, ou NULL se a Meta repetiu um aviso já gravado.
-- Avisa (NOTIFY com_recebidas) para o chatbot reagir na hora, quando existir.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_com_registrar_recebida(
  p_id_externo  varchar,
  p_remetente   varchar,
  p_nome        varchar,
  p_tipo        varchar,
  p_texto       text,
  p_data        timestamptz,
  p_payload     jsonb DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
  v_id bigint;
BEGIN
  INSERT INTO sirf.com_mensagens_recebidas
         (rece_id_externo, rece_remetente, rece_nome, rece_tipo, rece_texto, rece_dat_mensagem, rece_payload)
  VALUES (p_id_externo, regexp_replace(p_remetente, '\D', '', 'g'), p_nome, coalesce(p_tipo, 'desconhecido'),
          p_texto, coalesce(p_data, now()), p_payload)
  ON CONFLICT (rece_id_externo) DO NOTHING
  RETURNING id INTO v_id;

  IF v_id IS NOT NULL THEN
    PERFORM pg_notify('com_recebidas', v_id::text);
  END IF;
  RETURN v_id;
END;
$$;

-- -----------------------------------------------------------------------------
-- Registrar a situação de entrega de uma mensagem nossa.
-- Nunca "volta atrás": se já foi lida, um aviso atrasado de "entregue" não muda nada.
-- Devolve true se achou a mensagem.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_com_registrar_entrega(
  p_id_externo  varchar,
  p_status      varchar,
  p_data        timestamptz,
  p_erro        text DEFAULT NULL
) RETURNS boolean
LANGUAGE plpgsql
AS $$
DECLARE
  v_ordem_nova int := CASE lower(p_status) WHEN 'sent' THEN 1 WHEN 'delivered' THEN 2 WHEN 'read' THEN 3
                                           WHEN 'failed' THEN 4 ELSE 0 END;
BEGIN
  IF v_ordem_nova = 0 THEN
    RETURN false;   -- situação que não acompanhamos
  END IF;

  UPDATE sirf.com_notificacoes n
     SET noti_entrega     = lower(p_status),
         noti_dat_entrega = CASE WHEN lower(p_status) IN ('delivered', 'read')
                                 THEN coalesce(n.noti_dat_entrega, p_data) ELSE n.noti_dat_entrega END,
         noti_dat_leitura = CASE WHEN lower(p_status) = 'read' THEN p_data ELSE n.noti_dat_leitura END,
         noti_erro        = CASE WHEN lower(p_status) = 'failed' THEN left(p_erro, 2000) ELSE n.noti_erro END
   WHERE n.noti_id_externo = p_id_externo
     AND v_ordem_nova > CASE n.noti_entrega WHEN 'sent' THEN 1 WHEN 'delivered' THEN 2 WHEN 'read' THEN 3
                                            WHEN 'failed' THEN 4 ELSE 0 END;
  RETURN FOUND OR EXISTS (SELECT 1 FROM sirf.com_notificacoes WHERE noti_id_externo = p_id_externo);
END;
$$;

-- Conferência
SELECT 'com_mensagens_recebidas' AS tabela, count(*) FROM sirf.com_mensagens_recebidas;
