"""API do SIRF - Cadastro de Pessoas.

Rodar (dentro da pasta backend):  uvicorn app.main:app --reload
Documentação interativa:          http://localhost:8000/docs
"""

import logging
import psycopg
from fastapi import Depends, FastAPI, Query, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from psycopg import Connection, errors

from . import assistente, comunicacao_rotas, config, oauth, rotas_api, servico, whatsapp_rotas
from .atendimento import rotas as rotas_atendimento
from .atividades import rotas as rotas_atividades
from .banco import conexao
from .dependencias import token_da_requisicao as _token
from .dependencias import usuario_logado
from .esquemas import (Login, PaginaPessoas, PerguntaChat, Pessoa, PessoaEntrada, RegistroHistorico, RespostaChat,
                       Sessao, Usuario)

logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")

app = FastAPI(title="SIRF - Pessoas", version="0.2.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=config.ORIGENS_PERMITIDAS,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ----------------------------------------------------------------------------
# Erros: sempre {"mensagem": "...", "erros": {"campo": "mensagem"}}
# ----------------------------------------------------------------------------
_MENSAGENS_PYDANTIC = {
    "string_too_long": lambda ctx: f"Use no máximo {ctx.get('max_length')} caracteres.",
    "string_too_short": lambda ctx: "Preenchimento obrigatório.",
    "missing": lambda ctx: "Preenchimento obrigatório.",
    "date_parsing": lambda ctx: "Data inválida.",
    "date_from_datetime_parsing": lambda ctx: "Data inválida.",
    "int_parsing": lambda ctx: "Informe um número inteiro.",
    "int_from_float": lambda ctx: "Informe um número inteiro.",
    "extra_forbidden": lambda ctx: "Campo não reconhecido.",
    "decimal_parsing": lambda ctx: "Informe um número.",
    "decimal_max_places": lambda ctx: f"Use no máximo {ctx.get('decimal_places')} casas decimais.",
    "decimal_max_digits": lambda ctx: "Número grande demais.",
    "decimal_whole_digits": lambda ctx: "Número grande demais.",
}


@app.exception_handler(servico.ErroNegocio)
async def _erro_negocio(_: Request, erro: servico.ErroNegocio):
    return JSONResponse(status_code=erro.status, content={"mensagem": erro.mensagem, "erros": erro.erros})


@app.exception_handler(oauth.ErroOAuth)
async def _erro_oauth(_: Request, erro: oauth.ErroOAuth):
    # Formato do OAuth2 (RFC 6749/6750), o mesmo que o ORDS devolve
    cabecalhos = {"Cache-Control": "no-store"}
    if erro.status == 401:
        cabecalhos["WWW-Authenticate"] = f'Bearer error="{erro.erro}"'
    return JSONResponse(status_code=erro.status, headers=cabecalhos,
                        content={"error": erro.erro, "error_description": erro.descricao})


@app.exception_handler(assistente.ErroAssistente)
async def _erro_assistente(_: Request, erro: assistente.ErroAssistente):
    return JSONResponse(status_code=503, content={"mensagem": str(erro), "erros": {}})


@app.exception_handler(RequestValidationError)
async def _erro_validacao(_: Request, erro: RequestValidationError):
    erros = {}
    for item in erro.errors():
        campo = str(item["loc"][-1])
        tradutor = _MENSAGENS_PYDANTIC.get(item["type"])
        erros[campo] = tradutor(item.get("ctx") or {}) if tradutor else "Valor inválido."
    return JSONResponse(status_code=422, content={"mensagem": "Confira os campos destacados.", "erros": erros})


# Última barreira quando duas gravações chegam ao mesmo tempo: a regra única do banco segura
_DUPLICIDADES = {
    "uk_il_atividades_codigo": ("Já existe uma atividade com este código.", "ativ_cod_atividade"),
    "uk_rf_lista_servicos_codigo": ("Este código de serviço acabou de ser cadastrado. Salve de novo.", "cod_servico"),
}


@app.exception_handler(errors.UniqueViolation)
async def _erro_duplicidade(_: Request, erro: errors.UniqueViolation):
    mensagem, campo = _DUPLICIDADES.get(erro.diag.constraint_name, ("Este documento já está cadastrado.", None))
    return JSONResponse(status_code=409, content={"mensagem": mensagem, "erros": {campo: mensagem} if campo else {}})


@app.exception_handler(errors.ForeignKeyViolation)
async def _erro_vinculo(_: Request, erro: errors.ForeignKeyViolation):
    # Exclusão de um registro que outro passou a usar entre a conferência e o DELETE
    return JSONResponse(status_code=409, content={
        "mensagem": "O registro está sendo usado em outro cadastro e não pode ser excluído.", "erros": {}})


@app.exception_handler(errors.CheckViolation)
async def _erro_regra_banco(_: Request, erro: errors.CheckViolation):
    return JSONResponse(status_code=422, content={
        "mensagem": f"O banco recusou os dados (regra {erro.diag.constraint_name}).", "erros": {}})


@app.exception_handler(psycopg.OperationalError)
async def _erro_conexao(_: Request, erro: psycopg.OperationalError):
    return JSONResponse(status_code=503, content={
        "mensagem": "Não foi possível conectar ao banco. Verifique se o PostgreSQL está rodando "
                    "e o DATABASE_URL no arquivo backend/.env.", "erros": {}})


# ----------------------------------------------------------------------------
# Acesso
# ----------------------------------------------------------------------------
@app.post("/api/login", response_model=Sessao)
def entrar(dados: Login, conn: Connection = Depends(conexao)):
    return servico.entrar(conn, dados.login, dados.senha)


@app.post("/api/logout", status_code=204)
def sair(token: str | None = Depends(_token), conn: Connection = Depends(conexao)):
    if token:
        servico.sair(conn, token)


@app.get("/api/eu", response_model=Usuario)
def eu(usuario: dict = Depends(usuario_logado)):
    return {"login": usuario["usua_login"], "nome": usuario["usua_nome"]}


# ----------------------------------------------------------------------------
# Pessoas (todas exigem login)
# ----------------------------------------------------------------------------
@app.get("/api/pessoas", response_model=PaginaPessoas)
def buscar_pessoas(
    codigo: int | None = Query(None, ge=1),
    nome: str | None = Query(None, max_length=250),
    cpf: str | None = Query(None, max_length=20),
    cnpj: str | None = Query(None, max_length=20),
    pagina: int = Query(1, ge=1),
    tamanho: int = Query(15, ge=1, le=100),
    conn: Connection = Depends(conexao),
    _: dict = Depends(usuario_logado),
):
    return servico.buscar(conn, codigo, nome, cpf, cnpj, pagina, tamanho)


@app.get("/api/pessoas/{pessoa_id}", response_model=Pessoa)
def obter_pessoa(pessoa_id: int, conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return servico.obter(conn, pessoa_id)


@app.post("/api/pessoas", response_model=Pessoa, status_code=201)
def criar_pessoa(entrada: PessoaEntrada, conn: Connection = Depends(conexao),
                 usuario: dict = Depends(usuario_logado)):
    return servico.criar(conn, entrada.model_dump(), usuario["usua_login"])


@app.put("/api/pessoas/{pessoa_id}", response_model=Pessoa)
def alterar_pessoa(pessoa_id: int, entrada: PessoaEntrada, conn: Connection = Depends(conexao),
                   usuario: dict = Depends(usuario_logado)):
    return servico.alterar(conn, pessoa_id, entrada.model_dump(), usuario["usua_login"])


@app.post("/api/pessoas/{pessoa_id}/inativar", response_model=Pessoa)
def inativar_pessoa(pessoa_id: int, conn: Connection = Depends(conexao),
                    usuario: dict = Depends(usuario_logado)):
    return servico.definir_ativo(conn, pessoa_id, False, usuario["usua_login"])


@app.post("/api/pessoas/{pessoa_id}/ativar", response_model=Pessoa)
def ativar_pessoa(pessoa_id: int, conn: Connection = Depends(conexao),
                  usuario: dict = Depends(usuario_logado)):
    return servico.definir_ativo(conn, pessoa_id, True, usuario["usua_login"])


@app.get("/api/pessoas/{pessoa_id}/historico", response_model=list[RegistroHistorico])
def historico_pessoa(pessoa_id: int, conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return servico.historico(conn, pessoa_id)


# ----------------------------------------------------------------------------
# Mobiliário
# ----------------------------------------------------------------------------
app.include_router(rotas_atividades.router)

# Atendimento ao contribuinte: pesquisa, débitos, lançamento e extrato (RF00220, RF00221, RF00115)
app.include_router(rotas_atendimento.router)

# API de integração para outros sistemas (OAuth2 client credentials, como no ORDS)
app.include_router(rotas_api.router_oauth)
app.include_router(rotas_api.router_v1)

# Central de comunicação - tela de conversas do WhatsApp (exige login)
app.include_router(whatsapp_rotas.router)
app.include_router(whatsapp_rotas.router_interno)
# Central de comunicação - telas de e-mail e SMS (exige login)
app.include_router(comunicacao_rotas.router)


# ----------------------------------------------------------------------------
# Assistente de IA (Gemini / OpenRouter) - só leitura, exige login
# ----------------------------------------------------------------------------
@app.post("/api/chat", response_model=RespostaChat)
def conversar(dados: PerguntaChat, _: dict = Depends(usuario_logado)):
    historico = [m.model_dump() for m in dados.historico]
    return assistente.perguntar(dados.pergunta.strip(), historico)
