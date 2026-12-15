-- =============================================================================
-- 11_whatsapp.sql  -  Central de comunicação: canal WhatsApp (Cloud API da Meta)
-- Rodar DEPOIS do 10_comunicacao.sql. Pode rodar mais de uma vez.
--
-- Regra do WhatsApp que e-mail e SMS não têm:
--   * Fora da "janela de 24 h" (24 h desde a última mensagem que a PESSOA mandou),
--     a empresa só pode enviar MODELO APROVADO PELA META (template), ex.: hello_world.
--   * Dentro da janela, pode enviar texto livre.
--
-- Por isso um modelo do canal WHATSAPP pode ser:
--   * texto livre (como os de e-mail/SMS): mode_wa_template vazio;
--   * template da Meta: mode_wa_template = nome aprovado na Meta, mode_wa_idioma = en_US, pt_BR...
--     e mode_wa_parametros = nomes das variáveis na ordem dos {{1}}, {{2}}... do template.
-- =============================================================================

SET search_path TO sirf, public;

ALTER TABLE sirf.com_modelos
  ADD COLUMN IF NOT EXISTS mode_wa_template    varchar(100),
  ADD COLUMN IF NOT EXISTS mode_wa_idioma      varchar(10),
  ADD COLUMN IF NOT EXISTS mode_wa_parametros  text[];

ALTER TABLE sirf.com_notificacoes
  ADD COLUMN IF NOT EXISTS noti_wa_template    varchar(100),
  ADD COLUMN IF NOT EXISTS noti_wa_idioma      varchar(10),
  ADD COLUMN IF NOT EXISTS noti_wa_parametros  jsonb;   -- valores na ordem do template

-- -----------------------------------------------------------------------------
-- Enfileirar (mesma função do 10_comunicacao.sql, agora levando o template do WhatsApp)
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
  v_canal       varchar := upper(trim(p_canal));
  v_destino     varchar := trim(p_destino);
  v_variaveis   jsonb   := coalesce(p_variaveis, '{}'::jsonb);
  v_modelo      sirf.com_modelos%ROWTYPE;
  v_assunto     varchar;
  v_corpo       text;
  v_var         record;
  v_parametros  jsonb;
  v_faltando    text;
  v_id          bigint;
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
  FOR v_var IN SELECT key, value FROM jsonb_each_text(v_variaveis) LOOP
    v_assunto := replace(v_assunto, '{{' || v_var.key || '}}', coalesce(v_var.value, ''));
    v_corpo   := replace(v_corpo,   '{{' || v_var.key || '}}', coalesce(v_var.value, ''));
  END LOOP;

  IF v_corpo ~ '\{\{\w+\}\}' OR coalesce(v_assunto, '') ~ '\{\{\w+\}\}' THEN
    RAISE EXCEPTION 'Faltam variáveis para o modelo %: %', v_modelo.mode_codigo,
      (SELECT string_agg(DISTINCT m[1], ', ')
         FROM regexp_matches(coalesce(v_assunto, '') || ' ' || v_corpo, '\{\{(\w+)\}\}', 'g') AS m)
      USING ERRCODE = '22023';
  END IF;

  -- Template da Meta: monta a lista de valores na ordem dos {{1}}, {{2}}... do template
  IF v_modelo.mode_wa_template IS NOT NULL THEN
    SELECT string_agg(nome, ', ') INTO v_faltando
      FROM unnest(coalesce(v_modelo.mode_wa_parametros, '{}')) AS nome
     WHERE NOT v_variaveis ? nome;
    IF v_faltando IS NOT NULL THEN
      RAISE EXCEPTION 'Faltam variáveis para o template %: %', v_modelo.mode_wa_template, v_faltando
        USING ERRCODE = '22023';
    END IF;
    SELECT coalesce(jsonb_agg(v_variaveis ->> nome ORDER BY ordem), '[]'::jsonb) INTO v_parametros
      FROM unnest(coalesce(v_modelo.mode_wa_parametros, '{}')) WITH ORDINALITY AS t(nome, ordem);
  END IF;

  INSERT INTO sirf.com_notificacoes (noti_canal, noti_destino, pess_id, mode_codigo, noti_assunto, noti_corpo, noti_origem,
                                     noti_wa_template, noti_wa_idioma, noti_wa_parametros)
  VALUES (v_canal, v_destino, p_pess_id, v_modelo.mode_codigo, v_assunto, v_corpo, coalesce(p_origem, 'SIRF'),
          v_modelo.mode_wa_template, v_modelo.mode_wa_idioma, v_parametros)
  RETURNING id INTO v_id;

  PERFORM pg_notify('com_notificacoes', v_canal);
  RETURN v_id;
END;
$$;

-- -----------------------------------------------------------------------------
-- Reservar: agora devolve também o template (a função muda de formato: precisa DROP antes)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS sirf.fn_com_reservar(varchar, int);

CREATE FUNCTION sirf.fn_com_reservar(p_canal varchar, p_limite int DEFAULT 10)
RETURNS TABLE (id bigint, destino varchar, assunto varchar, corpo text, tentativa smallint,
               template varchar, idioma varchar, parametros jsonb)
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
  RETURNING n.id, n.noti_destino, n.noti_assunto, n.noti_corpo, n.noti_tentativas,
            n.noti_wa_template, n.noti_wa_idioma, n.noti_wa_parametros
$$;

-- -----------------------------------------------------------------------------
-- Modelos de WhatsApp
-- -----------------------------------------------------------------------------
INSERT INTO sirf.com_modelos (mode_codigo, mode_canal, mode_descricao, mode_assunto, mode_corpo,
                              mode_wa_template, mode_wa_idioma, mode_wa_parametros) VALUES
  ('HELLO_WORLD', 'WHATSAPP', 'Template hello_world da Meta (já aprovado; serve fora da janela de 24 h)',
   NULL, 'Hello World (template da Meta)', 'hello_world', 'en_US', NULL),
  ('TESTE', 'WHATSAPP', 'Teste em texto livre (só funciona dentro da janela de 24 h)',
   NULL, 'SIRF: olá, {{nome}}! Este é um teste da central de comunicação pelo WhatsApp.', NULL, NULL, NULL)
ON CONFLICT (mode_codigo, mode_canal) DO NOTHING;

-- Conferência
SELECT mode_codigo, mode_canal, mode_wa_template, mode_descricao FROM sirf.com_modelos ORDER BY 2, 1;
