"""Telas de envio de e-mail e SMS da central de comunicação (exige login do SIRF).

  GET  /api/comunicacao/modelos?canal=EMAIL   -> modelos do canal, com as variáveis que cada um pede
  GET  /api/comunicacao/envios?canal=SMS      -> últimos envios do canal, com a situação
  POST /api/comunicacao/enviar                -> põe na fila (por modelo ou texto livre)

Quem envia é o serviço Node; aqui só entra na fila (sirf.fn_com_enfileirar), como em todo o sistema.
"""

import logging
from datetime import datetime
from typing import Literal

import psycopg
from fastapi import APIRouter, Depends, Query
from psycopg import Connection
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field, model_validator

from . import comunicacao, servico
from .banco import conexao
from .dependencias import usuario_logado

log = logging.getLogger("sirf.comunicacao")

router = APIRouter(prefix="/api/comunicacao", tags=["Central de comunicação - e-mail e SMS"])

Canal = Literal["EMAIL", "SMS"]


class Modelo(BaseModel):
    codigo: str
    canal: str
    descricao: str
    assunto: str | None
    corpo: str
    variaveis: list[str]


class Envio(BaseModel):
    id: int
    canal: str
    destino: str
    modelo: str | None
    assunto: str | None
    texto: str | None
    situacao: str
    tentativas: int
    erro: str | None
    origem: str
    provedor: str | None
    data_inclusao: datetime
    data_envio: datetime | None


class PedidoEnvio(BaseModel):
    canal: Canal
    destino: str = Field(min_length=5, max_length=200)
    # Por modelo...
    modelo: str | None = Field(None, max_length=50)
    variaveis: dict[str, str] = Field(default_factory=dict)
    # ...ou texto livre
    assunto: str | None = Field(None, max_length=200)
    texto: str | None = Field(None, max_length=10000)

    @model_validator(mode="after")
    def _conferir(self):
        livre = bool((self.texto or "").strip())
        if livre == bool(self.modelo):
            raise ValueError("Informe o texto OU o modelo.")
        if livre and self.canal == "EMAIL" and not (self.assunto or "").strip():
            raise ValueError("Informe o assunto do e-mail.")
        if livre and self.canal == "SMS" and len(self.texto) > 1000:
            raise ValueError("SMS com no máximo 1000 caracteres.")
        return self


@router.get("/modelos", response_model=list[Modelo])
def modelos(canal: Canal = Query(...), conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return conn.execute(
        """SELECT codigo, canal, descricao, assunto, corpo, variaveis
             FROM sirf.vw_com_modelos
            WHERE canal = %s AND codigo <> 'LIVRE'
            ORDER BY codigo""",
        (canal,),
    ).fetchall()


@router.get("/envios", response_model=list[Envio])
def envios(canal: Canal = Query(...), limite: int = Query(30, ge=1, le=200),
           conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return conn.execute(
        """SELECT id, canal, destino, modelo, assunto, texto, situacao, tentativas, erro, origem, provedor,
                  data_inclusao, data_envio
             FROM sirf.vw_com_envios
            WHERE canal = %s
            ORDER BY id DESC
            LIMIT %s""",
        (canal, limite),
    ).fetchall()


@router.post("/enviar", status_code=202, summary="Coloca um e-mail ou SMS na fila da central de comunicação")
def enviar(dados: PedidoEnvio, conn: Connection = Depends(conexao), usuario: dict = Depends(usuario_logado)):
    if (dados.texto or "").strip():
        modelo = "LIVRE"
        variaveis = {"texto": dados.texto.strip()}
        if dados.canal == "EMAIL":
            variaveis["assunto"] = dados.assunto.strip()
    else:
        modelo, variaveis = dados.modelo.upper(), dados.variaveis
    origem = f"SIRF:{usuario.get('usua_login', '?')}"
    try:
        novo_id = conn.execute(
            "SELECT sirf.fn_com_enfileirar(%s, %s, %s, %s::jsonb, %s) AS id",
            (dados.canal, dados.destino, modelo, Jsonb(variaveis), origem),
        ).fetchone()["id"]
    except psycopg.errors.InvalidParameterValue as erro:   # e-mail/telefone inválido, variável faltando...
        raise servico.ErroNegocio(erro.diag.message_primary or "Dados inválidos.")
    log.info("%s #%s enfileirado por %s (%s)", dados.canal, novo_id, origem, modelo)
    comunicacao.acordar()
    return {"id": novo_id, "situacao": "PENDENTE"}
