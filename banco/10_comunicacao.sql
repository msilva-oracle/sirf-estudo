-- =============================================================================
-- 10_comunicacao.sql  -  Central de comunicação: fila de notificações (e-mail, SMS, WhatsApp)
-- Pode rodar mais de uma vez.
--
-- Padrão "outbox" (fila no banco):
--   1. Quem quer avisar alguém (regra no banco, API, tela) só chama
--        sirf.fn_com_enfileirar('EMAIL', 'fulano@x.com', 'TESTE_EMAIL', '{"nome": "Fulano"}')
--      e a mensagem entra na fila como PENDENTE. Ninguém fala com o Brevo/Vonage direto.
--   2. O serviço Node (servicos/comunicacao) pega um lote com sirf.fn_com_reservar(...),
--      envia pelo provedor e devolve o resultado com sirf.fn_com_registrar_resultado(...).
--   3. Falhou? Volta para a fila com nova tentativa mais tarde (1 min, 5 min, 30 min).
--      Esgotou as tentativas, ou o erro é definitivo (e-mail inválido)? Fica como ERRO.
--
-- Toda mensagem fica registrada: dá para responder "o contribuinte foi avisado? quando?".
-- =============================================================================

SET search_path TO sirf, public;

-- -----------------------------------------------------------------------------
-- Modelos de mensagem: o texto fica no banco, não no código (mudar texto não exige deploy)
-- Variáveis no formato {{nome}}, {{vencimento}}...
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sirf.com_modelos (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  mode_codigo     varchar(50)   NOT NULL,
  mode_canal      varchar(10)   NOT NULL,
  mode_descricao  varchar(200)  NOT NULL,
  mode_assunto    varchar(200),                 -- só e-mail
  mode_corpo      text          NOT NULL,
  mode_sta_ativo  char(1)       NOT NULL DEFAULT 'S',
  CONSTRAINT ck_com_modelos_canal CHECK (mode_canal IN ('EMAIL', 'SMS', 'WHATSAPP')),
  CONSTRAINT ck_com_modelos_ativo CHECK (mode_sta_ativo IN ('S', 'N')),
  CONSTRAINT ck_com_modelos_codigo CHECK (mode_codigo = upper(mode_codigo))
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_com_modelos ON sirf.com_modelos (mode_codigo, mode_canal);

-- -----------------------------------------------------------------------------
-- A fila (outbox)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sirf.com_notificacoes (
  id                     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  noti_canal             varchar(10)   NOT NULL,
  noti_destino           varchar(200)  NOT NULL,      -- e-mail ou telefone
  pess_id                bigint,                      -- pessoa do cadastro, se houver
  mode_codigo            varchar(50),
  noti_assunto           varchar(200),
  noti_corpo             text          NOT NULL,      -- texto final, já com as variáveis
  noti_situacao          varchar(10)   NOT NULL DEFAULT 'PENDENTE',
  noti_tentativas        smallint      NOT NULL DEFAULT 0,
  noti_max_tentativas    smallint      NOT NULL DEFAULT 3,
  noti_proxima_tentativa timestamptz   NOT NULL DEFAULT now(),
  noti_provedor          varchar(30),                 -- brevo, vonage, simulado...
  noti_id_externo        varchar(200),                -- id da mensagem no provedor
  noti_erro              text,
  noti_origem            varchar(50)   NOT NULL,      -- quem pediu: sigla do cliente da API, SIRF...
  noti_dat_inclusao      timestamptz   NOT NULL DEFAULT now(),
  noti_dat_envio         timestamptz,
  CONSTRAINT ck_com_notif_canal CHECK (noti_canal IN ('EMAIL', 'SMS', 'WHATSAPP')),
  CONSTRAINT ck_com_notif_situacao CHECK (noti_situacao IN ('PENDENTE', 'ENVIANDO', 'ENVIADA', 'ERRO', 'CANCELADA'))
);

-- O serviço procura sempre "pendentes cuja hora chegou": índice só com o que interessa
CREATE INDEX IF NOT EXISTS ix_com_notif_fila
  ON sirf.com_notificacoes (noti_canal, noti_proxima_tentativa)
  WHERE noti_situacao IN ('PENDENTE', 'ENVIANDO');
CREATE INDEX IF NOT EXISTS ix_com_notif_pessoa ON sirf.com_notificacoes (pess_id);

-- -----------------------------------------------------------------------------
-- Enfileirar: valida, monta o texto a partir do modelo e grava como PENDENTE
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_com_enfileirar(
  p_canal      varchar,
  p_destino    varchar,
  p_modelo     varchar,
  p_variaveis  jsonb   DEFAULT '{}'::jsonb,
  p_origem     varchar DEFAULT 'SIRF',
  p_pess_id    bigint  DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
  v_canal    varchar := upper(trim(p_canal));
  v_destino  varchar := trim(p_destino);
  v_modelo   sirf.com_modelos%ROWTYPE;
  v_assunto  varchar;
  v_corpo    text;
  v_var      record;
  v_id       bigint;
BEGIN
  IF v_canal NOT IN ('EMAIL', 'SMS', 'WHATSAPP') THEN
    RAISE EXCEPTION 'Canal inválido: %. Use EMAIL, SMS ou WHATSAPP.', p_canal USING ERRCODE = '22023';
  END IF;

  IF v_canal = 'EMAIL' THEN
    v_destino := lower(v_destino);
    IF v_destino !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
      RAISE EXCEPTION 'E-mail inválido: %', p_destino USING ERRCODE = '22023';
    END IF;
  ELSE
    v_destino := regexp_replace(v_destino, '\D', '', 'g');           -- só dígitos
    IF length(v_destino) BETWEEN 10 AND 11 THEN
      v_destino := '55' || v_destino;                                  -- DDD + número: põe o 55 do Brasil
    END IF;
    IF length(v_destino) NOT BETWEEN 12 AND 15 THEN
      RAISE EXCEPTION 'Telefone inválido: %. Use DDD + número.', p_destino USING ERRCODE = '22023';
    END IF;
  END IF;

  SELECT * INTO v_modelo
    FROM sirf.com_modelos
   WHERE mode_codigo = upper(trim(p_modelo)) AND mode_canal = v_canal AND mode_sta_ativo = 'S';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Modelo % não existe (ou está inativo) para o canal %.', p_modelo, v_canal USING ERRCODE = '22023';
  END IF;

  -- Troca {{chave}} pelos valores recebidos
  v_assunto := v_modelo.mode_assunto;
  v_corpo   := v_modelo.mode_corpo;
  FOR v_var IN SELECT key, value FROM jsonb_each_text(coalesce(p_variaveis, '{}'::jsonb)) LOOP
    v_assunto := replace(v_assunto, '{{' || v_var.key || '}}', coalesce(v_var.value, ''));
    v_corpo   := replace(v_corpo,   '{{' || v_var.key || '}}', coalesce(v_var.value, ''));
  END LOOP;

  IF v_corpo ~ '\{\{\w+\}\}' OR coalesce(v_assunto, '') ~ '\{\{\w+\}\}' THEN
    RAISE EXCEPTION 'Faltam variáveis para o modelo %: %', v_modelo.mode_codigo,
      (SELECT string_agg(DISTINCT m[1], ', ')
         FROM regexp_matches(coalesce(v_assunto, '') || ' ' || v_corpo, '\{\{(\w+)\}\}', 'g') AS m)
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO sirf.com_notificacoes (noti_canal, noti_destino, pess_id, mode_codigo, noti_assunto, noti_corpo, noti_origem)
  VALUES (v_canal, v_destino, p_pess_id, v_modelo.mode_codigo, v_assunto, v_corpo, coalesce(p_origem, 'SIRF'))
  RETURNING id INTO v_id;

  -- Avisa quem estiver escutando (o serviço Node pode reagir na hora, sem esperar o próximo ciclo)
  PERFORM pg_notify('com_notificacoes', v_canal);
  RETURN v_id;
END;
$$;

-- -----------------------------------------------------------------------------
-- Reservar um lote para envio.
-- FOR UPDATE SKIP LOCKED: se houver dois serviços rodando, cada um pega mensagens diferentes.
-- Também recupera mensagens presas em ENVIANDO há mais de 10 min (serviço caiu no meio).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_com_reservar(p_canal varchar, p_limite int DEFAULT 10)
RETURNS TABLE (id bigint, destino varchar, assunto varchar, corpo text, tentativa smallint)
LANGUAGE sql
AS $$
  UPDATE sirf.com_notificacoes n
     SET noti_situacao = 'ENVIANDO',
         noti_tentativas = n.noti_tentativas + 1,
         noti_proxima_tentativa = now() + interval '10 minutes'
   WHERE n.id IN (
           SELECT f.id
             FROM sirf.com_notificacoes f
            WHERE f.noti_canal = upper(p_canal)
              AND f.noti_situacao IN ('PENDENTE', 'ENVIANDO')
              AND f.noti_proxima_tentativa <= now()
            ORDER BY f.noti_proxima_tentativa, f.id
            LIMIT p_limite
              FOR UPDATE SKIP LOCKED)
  RETURNING n.id, n.noti_destino, n.noti_assunto, n.noti_corpo, n.noti_tentativas
$$;

-- -----------------------------------------------------------------------------
-- Registrar o resultado do envio
--   sucesso            -> ENVIADA
--   falha temporária   -> volta para PENDENTE com espera crescente (1, 5, 30 min)
--   falha definitiva ou tentativas esgotadas -> ERRO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.fn_com_registrar_resultado(
  p_id          bigint,
  p_sucesso     boolean,
  p_provedor    varchar,
  p_id_externo  varchar DEFAULT NULL,
  p_erro        text    DEFAULT NULL,
  p_definitivo  boolean DEFAULT false
) RETURNS varchar
LANGUAGE plpgsql
AS $$
DECLARE
  v_situacao varchar;
BEGIN
  UPDATE sirf.com_notificacoes n
     SET noti_situacao = CASE
                           WHEN p_sucesso THEN 'ENVIADA'
                           WHEN p_definitivo OR n.noti_tentativas >= n.noti_max_tentativas THEN 'ERRO'
                           ELSE 'PENDENTE'
                         END,
         noti_proxima_tentativa = CASE n.noti_tentativas
                                    WHEN 1 THEN now() + interval '1 minute'
                                    WHEN 2 THEN now() + interval '5 minutes'
                                    ELSE now() + interval '30 minutes'
                                  END,
         noti_provedor   = p_provedor,
         noti_id_externo = coalesce(p_id_externo, n.noti_id_externo),
         noti_erro       = CASE WHEN p_sucesso THEN NULL ELSE left(p_erro, 2000) END,
         noti_dat_envio  = CASE WHEN p_sucesso THEN now() ELSE n.noti_dat_envio END
   WHERE n.id = p_id AND n.noti_situacao = 'ENVIANDO'
  RETURNING n.noti_situacao INTO v_situacao;
  RETURN v_situacao;   -- NULL se a mensagem não estava em envio (ex.: cancelada no meio)
END;
$$;

-- -----------------------------------------------------------------------------
-- Modelos iniciais
-- -----------------------------------------------------------------------------
INSERT INTO sirf.com_modelos (mode_codigo, mode_canal, mode_descricao, mode_assunto, mode_corpo) VALUES
  ('TESTE', 'EMAIL', 'Teste da central de comunicação',
   'SIRF - teste de envio',
   'Olá, {{nome}}!' || E'\n\n' ||
   'Este é um e-mail de teste da central de comunicação do SIRF.' || E'\n\n' ||
   'Prefeitura Modelo'),
  ('AVISO_VENCIMENTO', 'EMAIL', 'Aviso de débito perto do vencimento',
   'Seu débito vence em {{vencimento}}',
   'Prezado(a) {{nome}},' || E'\n\n' ||
   'Lembramos que o débito {{descricao}}, no valor de R$ {{valor}}, vence em {{vencimento}}.' || E'\n\n' ||
   'Evite multa e juros: pague até a data de vencimento.' || E'\n\n' ||
   'Prefeitura Modelo'),
  ('TESTE', 'SMS', 'Teste da central de comunicação',
   NULL, 'SIRF: teste de envio de SMS para {{nome}}.'),
  ('AVISO_VENCIMENTO', 'SMS', 'Aviso de débito perto do vencimento',
   NULL, 'Prefeitura Modelo: seu débito de R$ {{valor}} vence em {{vencimento}}. Evite multa e juros.')
ON CONFLICT (mode_codigo, mode_canal) DO NOTHING;

-- Conferência rápida
SELECT mode_codigo, mode_canal, mode_descricao FROM sirf.com_modelos ORDER BY 1, 2;
