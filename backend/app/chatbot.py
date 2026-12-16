"""Chatbot do WhatsApp: o assistente de IA atende quem manda mensagem para a prefeitura.

Fluxo (chamado pelo serviço Node logo depois de gravar a mensagem recebida):
  1. reserva a mensagem (fn_com_bot_reservar) para não responder duas vezes;
  2. regras de quando o robô fica quieto:
       * chegou outra mensagem do mesmo número logo depois  -> responde só a mais nova;
       * um atendente respondeu pela tela há pouco (2 h)     -> o humano está no atendimento;
  3. pergunta ao assistente no perfil PÚBLICO (sem dados de contribuintes);
  4. o assistente respondeu?           -> envia e marca RESPONDIDA;
     não pode/sabe ("[ATENDENTE] ...") -> avisa a pessoa e deixa a mensagem NOVA para a tela de conversas.

Segurança: no WhatsApp ninguém está identificado, então o perfil público não tem a ferramenta
de busca de pessoas, só os totais do cadastro.
"""

import logging

import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

from . import assistente, comunicacao, config

log = logging.getLogger("sirf.chatbot")

MARCA_ATENDENTE = "[ATENDENTE]"
ORIGEM_ROBO = "CHATBOT"
ORIGEM_ENCAMINHAMENTO = "CHATBOT:ATENDENTE"
AVISO_PADRAO = "Vou passar sua mensagem para um atendente da prefeitura, que vai continuar o atendimento por aqui."
AVISO_SO_TEXTO = "Recebi sua mensagem. Por enquanto eu só consigo ler texto; um atendente vai ver em breve."


def interpretar(resposta: str) -> tuple[bool, str]:
    """(encaminhar_para_humano, texto_para_enviar) a partir do que o assistente respondeu."""
    texto = (resposta or "").strip()
    if not texto:
        return True, AVISO_PADRAO
    if MARCA_ATENDENTE in texto:
        aviso = texto.replace(MARCA_ATENDENTE, "").strip()
        return True, aviso or AVISO_PADRAO
    return False, texto[:4096]


def processar(recebida_id: int) -> str:
    """Atende uma mensagem recebida. Devolve o que foi feito (para log e testes)."""
    if not config.CHATBOT_WHATSAPP:
        return "DESLIGADO"

    with psycopg.connect(config.DATABASE_URL, row_factory=dict_row, autocommit=True) as conn:
        msg = conn.execute("SELECT * FROM sirf.fn_com_bot_reservar(%s)", (recebida_id,)).fetchone()
        if not msg:
            return "JA_TRATADA"
        telefone = msg["remetente"]

        def concluir(situacao: str) -> str:
            conn.execute("SELECT sirf.fn_com_bot_concluir(%s, %s)", (recebida_id, situacao))
            log.info("Chatbot: mensagem %s de %s -> %s", recebida_id, telefone, situacao)
            return situacao

        def enviar(texto: str, origem: str) -> None:
            conn.execute("SELECT sirf.fn_com_enfileirar('WHATSAPP', %s, 'LIVRE', %s::jsonb, %s)",
                         (telefone, Jsonb({"texto": texto}), origem))
            comunicacao.acordar()

        def avisou_atendente_ha_pouco() -> bool:
            return bool(conn.execute(
                """SELECT 1 FROM sirf.vw_com_whatsapp_mensagens
                    WHERE telefone = %s AND direcao = 'ENVIADA' AND origem = %s
                      AND data > now() - interval '30 minutes' LIMIT 1""",
                (telefone, ORIGEM_ENCAMINHAMENTO)).fetchone())

        try:
            return _atender(conn, recebida_id, msg, telefone, concluir, enviar, avisou_atendente_ha_pouco)
        except Exception:
            log.exception("Chatbot: falha ao atender a mensagem %s", recebida_id)
            concluir("ERRO")   # continua NOVA: o atendente vê na tela
            raise


def _atender(conn, recebida_id, msg, telefone, concluir, enviar, avisou_atendente_ha_pouco) -> str:
        # Regra 1: chegou outra mensagem depois desta? A mais nova responde (com o histórico todo)
        if conn.execute("""SELECT 1 FROM sirf.com_mensagens_recebidas
                            WHERE rece_remetente = %s AND id > %s AND rece_situacao = 'NOVA' LIMIT 1""",
                        (telefone, recebida_id)).fetchone():
            return concluir("SUBSTITUIDA")

        # Regra 2: atendente humano respondeu pela tela há pouco (padrão 2 h)? O robô não se mete
        if conn.execute("""SELECT 1 FROM sirf.vw_com_whatsapp_mensagens
                            WHERE telefone = %s AND direcao = 'ENVIADA' AND origem LIKE 'SIRF:%%'
                              AND data > now() - make_interval(mins => %s) LIMIT 1""",
                        (telefone, config.CHATBOT_PAUSA_HUMANO_MINUTOS)).fetchone():
            return concluir("HUMANO")

        # Áudio, imagem...: o robô só lê texto
        if msg["tipo"] != "text" or not (msg["texto"] or "").strip():
            if not avisou_atendente_ha_pouco():
                enviar(AVISO_SO_TEXTO, ORIGEM_ENCAMINHAMENTO)
            return concluir("ENCAMINHADA")

        # Histórico das últimas 24 h, para o assistente entender a conversa
        anteriores = conn.execute(
            """SELECT direcao, texto FROM (
                 SELECT direcao, texto, data FROM sirf.vw_com_whatsapp_mensagens
                  WHERE telefone = %s AND data > now() - interval '24 hours' AND data < %s
                  ORDER BY data DESC LIMIT 10) ultimas
               ORDER BY data""",
            (telefone, msg["data"])).fetchall()
        historico = [{"papel": "assistente" if m["direcao"] == "ENVIADA" else "usuario", "texto": m["texto"] or ""}
                     for m in anteriores]

        try:
            resposta = assistente.perguntar(msg["texto"], historico, perfil="publico")["resposta"]
        except assistente.ErroAssistente as erro:
            log.warning("Chatbot: assistente indisponível (%s); encaminhando para atendente", erro)
            resposta = MARCA_ATENDENTE

        encaminhar, texto = interpretar(resposta)
        if encaminhar:
            if not avisou_atendente_ha_pouco():
                enviar(texto, ORIGEM_ENCAMINHAMENTO)
            return concluir("ENCAMINHADA")   # continua NOVA: aparece no contador da tela

        enviar(texto, ORIGEM_ROBO)
        conn.execute("SELECT sirf.fn_com_marcar_respondidas(%s)", (telefone,))
        return concluir("RESPONDIDA")
