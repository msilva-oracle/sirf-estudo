"""Tela de conversas do WhatsApp (central de comunicação), para os usuários do SIRF (exige login).

  GET  /api/whatsapp/conversas              -> lista de conversas (uma por telefone)
  GET  /api/whatsapp/conversas/{telefone}   -> mensagens enviadas e recebidas daquele telefone
  POST /api/whatsapp/enviar                 -> põe uma mensagem na fila (texto livre ou template)

Regras ficam no banco: views vw_com_whatsapp_* e as funções fn_com_enfileirar / fn_com_marcar_respondidas.
"""

import logging
import re
from datetime import datetime

import psycopg
import hmac

from fastapi import APIRouter, BackgroundTasks, Depends, Header, Query
from psycopg import Connection
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field, model_validator

from . import chatbot, comunicacao, config, servico
from .banco import conexao
from .dependencias import usuario_logado

log = logging.getLogger("sirf.whatsapp")

router = APIRouter(prefix="/api/whatsapp", tags=["Central de comunicação - WhatsApp"])
# Chamadas entre os serviços (Node -> Python), protegidas pela chave combinada COMUNICACAO_CHAVE
router_interno = APIRouter(prefix="/api/interno", tags=["Interno (entre serviços)"], include_in_schema=False)


class Conversa(BaseModel):
    telefone: str
    nome: str | None
    ultima_data: datetime
    ultima_mensagem: str | None
    ultima_direcao: str
    nao_respondidas: int
    janela_aberta: bool
    janela_ate: datetime | None


class MensagemConversa(BaseModel):
    direcao: str            # ENVIADA ou RECEBIDA
    id: int
    texto: str | None
    modelo: str | None
    data: datetime
    situacao: str
    entrega: str | None
    erro: str | None
    origem: str | None


class DetalheConversa(BaseModel):
    telefone: str
    nome: str | None
    janela_aberta: bool
    janela_ate: datetime | None
    mensagens: list[MensagemConversa]


class EnvioWhatsapp(BaseModel):
    telefone: str = Field(min_length=10, max_length=30)
    texto: str | None = Field(None, max_length=4096)
    modelo: str | None = Field(None, max_length=50, description="Template da Meta, ex.: HELLO_WORLD")

    @model_validator(mode="after")
    def _um_ou_outro(self):
        if bool((self.texto or "").strip()) == bool(self.modelo):
            raise ValueError("Informe o texto OU o modelo.")
        return self


def _so_digitos(telefone: str) -> str:
    digitos = re.sub(r"\D", "", telefone)
    return "55" + digitos if len(digitos) in (10, 11) else digitos


@router.get("/conversas", response_model=list[Conversa])
def conversas(conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return conn.execute(
        """SELECT telefone, nome, ultima_data, ultima_mensagem, ultima_direcao, nao_respondidas,
                  janela_aberta, janela_ate
             FROM sirf.vw_com_whatsapp_conversas
            ORDER BY ultima_data DESC
            LIMIT 100"""
    ).fetchall()


@router.get("/conversas/{telefone}", response_model=DetalheConversa)
def conversa(telefone: str, limite: int = Query(200, ge=1, le=500),
             conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    telefone = _so_digitos(telefone)
    resumo = conn.execute(
        "SELECT nome, janela_aberta, janela_ate FROM sirf.vw_com_whatsapp_conversas WHERE telefone = %s",
        (telefone,),
    ).fetchone() or {"nome": None, "janela_aberta": False, "janela_ate": None}
    mensagens = conn.execute(
        """SELECT * FROM (
             SELECT direcao, id, texto, modelo, data, situacao, entrega, erro, origem
               FROM sirf.vw_com_whatsapp_mensagens
              WHERE telefone = %s
              ORDER BY data DESC
              LIMIT %s) ultimas
           ORDER BY data""",
        (telefone, limite),
    ).fetchall()
    return {"telefone": telefone, **resumo, "mensagens": mensagens}


@router.post("/enviar", status_code=202, summary="Envia pelo WhatsApp (entra na fila da central de comunicação)")
def enviar(dados: EnvioWhatsapp, conn: Connection = Depends(conexao), usuario: dict = Depends(usuario_logado)):
    texto = (dados.texto or "").strip()
    modelo, variaveis = ("LIVRE", {"texto": texto}) if texto else (dados.modelo.upper(), {})
    origem = f"SIRF:{usuario.get('usua_login', '?')}"
    try:
        novo_id = conn.execute(
            "SELECT sirf.fn_com_enfileirar('WHATSAPP', %s, %s, %s::jsonb, %s) AS id",
            (dados.telefone, modelo, Jsonb(variaveis), origem),
        ).fetchone()["id"]
    except psycopg.errors.InvalidParameterValue as erro:
        raise servico.ErroNegocio(erro.diag.message_primary or "Dados inválidos.")
    if texto:
        conn.execute("SELECT sirf.fn_com_marcar_respondidas(%s)", (_so_digitos(dados.telefone),))
    log.info("WhatsApp #%s enfileirado por %s (%s)", novo_id, origem, modelo)
    comunicacao.acordar()
    return {"id": novo_id, "situacao": "PENDENTE"}


@router_interno.post("/whatsapp/chatbot/{recebida_id}", status_code=202)
def acionar_chatbot(recebida_id: int, tarefas: BackgroundTasks,
                    x_comunicacao_chave: str | None = Header(None)):
    """O serviço Node chama aqui quando chega mensagem. Responde na hora e o robô trabalha em seguida."""
    if not config.COMUNICACAO_CHAVE or not hmac.compare_digest(x_comunicacao_chave or "", config.COMUNICACAO_CHAVE):
        raise servico.NaoAutenticado("Chave inválida.")
    tarefas.add_task(chatbot.processar, recebida_id)
    return {"recebida_id": recebida_id, "chatbot": config.CHATBOT_WHATSAPP}
