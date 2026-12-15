"""API de integração para outros sistemas, protegida por OAuth2 (client credentials).

  POST /oauth/token                    -> pega o token (vale 1 hora)
  GET  /api/v1/indicadores/pessoas     -> escopo indicadores:ler
  POST /api/v1/perguntar               -> escopo assistente:perguntar

Teste pelo navegador em /docs: botão "Authorize", informe client_id e client_secret.
Pela linha de comando (igual ao ORDS):
  curl -u CLIENT_ID:CLIENT_SECRET -d grant_type=client_credentials https://.../oauth/token
  curl -H "Authorization: Bearer TOKEN" https://.../api/v1/indicadores/pessoas
"""

import logging

from fastapi import APIRouter, Depends, Header, Request, Security
from fastapi.openapi.models import OAuthFlowClientCredentials
from fastapi.openapi.models import OAuthFlows as OAuthFlowsModel
from fastapi.responses import JSONResponse
from fastapi.security import OAuth2, SecurityScopes
from psycopg import Connection
from pydantic import BaseModel, Field

from . import assistente, oauth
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
