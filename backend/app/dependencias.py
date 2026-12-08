"""Dependências comuns dos endpoints (usadas pelo main.py e pelos módulos)."""

from fastapi import Depends, Header
from psycopg import Connection

from . import servico
from .banco import conexao


def token_da_requisicao(authorization: str | None = Header(None)) -> str | None:
    """O navegador manda "Authorization: Bearer <token>" em toda chamada."""
    if authorization and authorization.lower().startswith("bearer "):
        return authorization[7:].strip()
    return None


def usuario_logado(token: str | None = Depends(token_da_requisicao), conn: Connection = Depends(conexao)) -> dict:
    return servico.usuario_da_sessao(conn, token)
