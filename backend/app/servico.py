"""Casos de uso: juntam as regras de negócio com o acesso a dados."""

import math

from psycopg import Connection

from . import config, regras, repositorio, seguranca


class ErroNegocio(Exception):
    status = 422

    def __init__(self, mensagem: str, erros: dict | None = None):
        super().__init__(mensagem)
        self.mensagem = mensagem
        self.erros = erros or {}


class NaoEncontrado(ErroNegocio):
    status = 404


class NaoAutenticado(ErroNegocio):
    status = 401


# ----------------------------------------------------------------------------
# Acesso
# ----------------------------------------------------------------------------
def entrar(conn: Connection, login: str, senha: str) -> dict:
    usuario = repositorio.obter_usuario_por_login(conn, login.strip())
    # Confere a senha mesmo quando o login não existe, para o tempo de resposta ser igual
    senha_ok = seguranca.conferir_senha(senha, usuario["usua_senha_hash"] if usuario else seguranca.HASH_FALSO)
    if not usuario or not senha_ok or usuario["usua_sta_ativo"] != "S":
        # Mensagem única: não revela se o erro foi no login ou na senha
        raise NaoAutenticado("Usuário ou senha incorretos.")

    token = seguranca.novo_token()
    repositorio.criar_sessao(conn, seguranca.hash_token(token), usuario["id"], config.SESSAO_HORAS)
    return {"token": token, "usuario": {"login": usuario["usua_login"], "nome": usuario["usua_nome"]}}


def usuario_da_sessao(conn: Connection, token: str | None) -> dict:
    usuario = repositorio.obter_usuario_da_sessao(conn, seguranca.hash_token(token)) if token else None
    if not usuario:
        raise NaoAutenticado("Sua sessão terminou. Entre novamente.")
    return usuario


def sair(conn: Connection, token: str) -> None:
    repositorio.encerrar_sessao(conn, seguranca.hash_token(token))


# ----------------------------------------------------------------------------
# Pessoas
# ----------------------------------------------------------------------------
def _verificar_duplicidade(conn: Connection, dados: dict, ignorar_id: int | None) -> dict:
    """No APEX a duplicidade só era checada na inclusão; aqui vale também na alteração."""
    erros = {}
    for coluna, nome in (("pess_num_cpf", "CPF"), ("pess_num_cgc", "CNPJ")):
        if dados.get(coluna):
            existente = repositorio.documento_em_uso(conn, coluna, dados[coluna], ignorar_id)
            if existente:
                erros[coluna] = f"Este {nome} já está cadastrado na pessoa de código {existente}."
    return erros


def buscar(conn: Connection, codigo, nome, cpf, cnpj, pagina: int, tamanho: int) -> dict:
    filtros, erros = regras.preparar_filtros(codigo, nome, cpf, cnpj)
    if erros:
        raise ErroNegocio("Confira os filtros destacados.", erros)
    itens, total = repositorio.buscar_pessoas(conn, filtros, tamanho, (pagina - 1) * tamanho)
    return {"itens": itens, "total": total, "pagina": pagina, "tamanho": tamanho,
            "paginas": max(1, math.ceil(total / tamanho))}


def obter(conn: Connection, pessoa_id: int) -> dict:
    pessoa = repositorio.obter_pessoa(conn, pessoa_id)
    if not pessoa:
        raise NaoEncontrado(f"Pessoa de código {pessoa_id} não encontrada.")
    return pessoa


def criar(conn: Connection, dados: dict, login: str) -> dict:
    dados, erros = regras.preparar(dados)
    erros |= _verificar_duplicidade(conn, dados, None)
    if erros:
        raise ErroNegocio("Confira os campos destacados.", erros)
    repositorio.definir_usuario(conn, login)
    return repositorio.inserir_pessoa(conn, dados)


def alterar(conn: Connection, pessoa_id: int, dados: dict, login: str) -> dict:
    obter(conn, pessoa_id)
    dados, erros = regras.preparar(dados)
    erros |= _verificar_duplicidade(conn, dados, pessoa_id)
    if erros:
        raise ErroNegocio("Confira os campos destacados.", erros)
    repositorio.definir_usuario(conn, login)
    return repositorio.atualizar_pessoa(conn, pessoa_id, dados)


def definir_ativo(conn: Connection, pessoa_id: int, ativo: bool, login: str) -> dict:
    obter(conn, pessoa_id)
    repositorio.definir_usuario(conn, login)
    return repositorio.definir_ativo(conn, pessoa_id, ativo)


def historico(conn: Connection, pessoa_id: int) -> list[dict]:
    obter(conn, pessoa_id)
    return repositorio.historico_pessoa(conn, pessoa_id)
