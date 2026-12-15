"""API de integração para outros sistemas, protegida por OAuth2 (client credentials).

  POST /oauth/token                    -> pega o token (vale 1 hora)
  GET  /api/v1/indicadores/pessoas     -> escopo indicadores:ler
  POST /api/v1/perguntar               -> escopo assistente:perguntar
  POST /api/v1/notificacoes            -> escopo notificacoes:enviar (entra na fila da central)
  GET  /api/v1/notificacoes/{id}       -> escopo notificacoes:enviar (situação do envio)

Teste pelo navegador em /docs: botão "Authorize", informe client_id e client_secret.
Pela linha de comando (igual ao ORDS):
  curl -u CLIENT_ID:CLIENT_SECRET -d grant_type=client_credentials https://.../oauth/token
  curl -H "Authorization: Bearer TOKEN" https://.../api/v1/indicadores/pessoas
"""

import logging
import threading
from datetime import datetime
from typing import Literal

import psycopg
from fastapi import APIRouter, Depends, Header, Request, Security
from fastapi.openapi.models import OAuthFlowClientCredentials
from fastapi.openapi.models import OAuthFlows as OAuthFlowsModel
from fastapi.responses import JSONResponse
from fastapi.security import OAuth2, SecurityScopes
from psycopg import Connection
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from . import assistente, config, oauth, servico
from .banco import conexao
from .esquemas import MensagemChat, RespostaChat

log = logging.getLogger("sirf.api")

# Descreve o OAuth2 para o Swagger (/docs) mostrar o botão Authorize
esquema_oauth = OAuth2(
    flows=OAuthFlowsModel(clientCredentials=OAuthFlowClientCredentials(tokenUrl="/oauth/token", scopes=oauth.ESCOPOS)),
    scheme_name="OAuth2 (client credentials)",
    auto_error=False,
)


def cliente_api(escopos: SecurityScopes, authorization: str | None = Security(esquema_oauth),
                conn: Connection = Depends(conexao)) -> dict:
    """Dependência das rotas protegidas: confere o Bearer e os escopos exigidos pela rota."""
    token = authorization[7:].strip() if authorization and authorization.lower().startswith("bearer ") else ""
    if not token:
        raise oauth.ErroOAuth(401, "invalid_token", "Envie o cabeçalho Authorization: Bearer <token>.")
    cliente = oauth.cliente_do_token(conn, token)
    if not cliente:
        raise oauth.ErroOAuth(401, "invalid_token", "Token inválido ou vencido. Peça um novo em /oauth/token.")
    oauth.conferir_escopos(cliente, escopos.scopes)
    return cliente


# ----------------------------------------------------------------------------
# Token
# ----------------------------------------------------------------------------
router_oauth = APIRouter(tags=["OAuth2"])


class Token(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    scope: str


@router_oauth.post(
    "/oauth/token",
    response_model=Token,
    summary="Pegar um token de acesso (client credentials)",
    description="Corpo application/x-www-form-urlencoded com grant_type=client_credentials. "
                "Credenciais no cabeçalho Authorization: Basic (como no ORDS) ou em client_id/client_secret no corpo. "
                "O token vale 1 hora; depois disso, peça outro.",
    openapi_extra={"requestBody": {"content": {"application/x-www-form-urlencoded": {"schema": {
        "type": "object",
        "required": ["grant_type"],
        "properties": {
            "grant_type": {"type": "string", "enum": ["client_credentials"]},
            "client_id": {"type": "string"},
            "client_secret": {"type": "string"},
            "scope": {"type": "string", "description": "Opcional, separados por espaço"},
        },
    }}}}},
)
async def token(request: Request, authorization: str | None = Header(None, include_in_schema=False),
                conn: Connection = Depends(conexao)):
    grant_type, client_id, client_secret, escopo = oauth.ler_pedido_token(await request.body(), authorization)
    resposta = oauth.emitir_token(conn, grant_type, client_id, client_secret, escopo)
    # A RFC 6749 pede que a resposta com token não fique em cache
    return JSONResponse(resposta, headers={"Cache-Control": "no-store", "Pragma": "no-cache"})


# ----------------------------------------------------------------------------
# API v1
# ----------------------------------------------------------------------------
router_v1 = APIRouter(prefix="/api/v1", tags=["API de integração v1"])


class IndicadoresPessoas(BaseModel):
    total: int
    fisicas: int
    juridicas: int
    ativas: int
    inativas: int
    cnpj_alfanumerico: int
    servidores: int


class PerguntaApi(BaseModel):
    pergunta: str = Field(min_length=1, max_length=1000, examples=["Quantas empresas têm CNPJ alfanumérico?"])
    historico: list[MensagemChat] = Field(default_factory=list, max_length=20)


@router_v1.get("/indicadores/pessoas", response_model=IndicadoresPessoas,
               summary="Totais do cadastro de Pessoas")
def indicadores_pessoas(conn: Connection = Depends(conexao),
                        cliente: dict = Security(cliente_api, scopes=["indicadores:ler"])):
    log.info("API indicadores/pessoas chamada por %s", cliente["sigla"])
    return conn.execute("SELECT * FROM sirf.fn_indicadores_pessoas()").fetchone()


@router_v1.post("/perguntar", response_model=RespostaChat,
                summary="Pergunta em português ao assistente de IA (somente leitura)")
def perguntar(dados: PerguntaApi, cliente: dict = Security(cliente_api, scopes=["assistente:perguntar"])):
    log.info("API perguntar chamada por %s", cliente["sigla"])
    return assistente.perguntar(dados.pergunta.strip(), [m.model_dump() for m in dados.historico])


# ----------------------------------------------------------------------------
# Central de comunicação: a API só coloca na fila; o serviço Node envia
# ----------------------------------------------------------------------------
class NotificacaoEntrada(BaseModel):
    canal: Literal["EMAIL", "SMS", "WHATSAPP"]
    destino: str = Field(min_length=5, max_length=200, examples=["fulano@exemplo.com"])
    modelo: str = Field(min_length=1, max_length=50, examples=["TESTE"])
    variaveis: dict[str, str | int | float] = Field(default_factory=dict, examples=[{"nome": "Fulano"}])
    pessoa_id: int | None = None


class NotificacaoSituacao(BaseModel):
    id: int
    canal: str
    destino: str
    modelo: str | None
    situacao: str
    tentativas: int
    erro: str | None
    data_inclusao: datetime
    data_envio: datetime | None


@router_v1.post("/notificacoes", response_model=NotificacaoSituacao, status_code=202,
                summary="Colocar uma mensagem na fila da central de comunicação")
def enfileirar_notificacao(dados: NotificacaoEntrada, conn: Connection = Depends(conexao),
                           cliente: dict = Security(cliente_api, scopes=["notificacoes:enviar"])):
    """202 = aceito: a mensagem entrou na fila e será enviada pelo serviço de comunicação.
    Acompanhe pelo GET /api/v1/notificacoes/{id}."""
    try:
        novo_id = conn.execute(
            "SELECT sirf.fn_com_enfileirar(%s, %s, %s, %s::jsonb, %s, %s) AS id",
            (dados.canal, dados.destino, dados.modelo, Jsonb(dados.variaveis),
             cliente["sigla"], dados.pessoa_id),
        ).fetchone()["id"]
    except psycopg.errors.InvalidParameterValue as erro:   # validação feita na função do banco
        raise servico.ErroNegocio(erro.diag.message_primary or "Dados inválidos.")
    log.info("Notificação %s enfileirada por %s (%s)", novo_id, cliente["sigla"], dados.canal)
    situacao = _situacao(conn, novo_id, cliente["sigla"])
    _acordar_comunicacao()
    return situacao


def _acordar_comunicacao() -> None:
    """Avisa o serviço Node que há mensagem na fila, sem fazer o cliente da API esperar.
    No Render gratuito o serviço pode estar dormindo: a chamada o acorda (leva até ~1 min)."""
    if not config.COMUNICACAO_URL:
        return

    def chamar():
        import httpx
        try:
            httpx.post(f"{config.COMUNICACAO_URL}/processar", timeout=90,
                       headers={"X-Comunicacao-Chave": config.COMUNICACAO_CHAVE})
        except httpx.HTTPError as erro:
            log.warning("Não consegui acordar a central de comunicação: %s", erro)

    threading.Thread(target=chamar, daemon=True).start()


@router_v1.get("/notificacoes/{notificacao_id}", response_model=NotificacaoSituacao,
               summary="Situação de uma mensagem (PENDENTE, ENVIANDO, ENVIADA, ERRO)")
def situacao_notificacao(notificacao_id: int, conn: Connection = Depends(conexao),
                         cliente: dict = Security(cliente_api, scopes=["notificacoes:enviar"])):
    return _situacao(conn, notificacao_id, cliente["sigla"])


def _situacao(conn: Connection, notificacao_id: int, origem: str) -> dict:
    # Cada cliente só enxerga as mensagens que ele mesmo pediu
    linha = conn.execute(
        """SELECT id, noti_canal AS canal, noti_destino AS destino, mode_codigo AS modelo,
                  noti_situacao AS situacao, noti_tentativas AS tentativas, noti_erro AS erro,
                  noti_dat_inclusao AS data_inclusao, noti_dat_envio AS data_envio
             FROM sirf.com_notificacoes WHERE id = %s AND noti_origem = %s""",
        (notificacao_id, origem),
    ).fetchone()
    if not linha:
        raise servico.NaoEncontrado("Notificação não encontrada.")
    return linha
