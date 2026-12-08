"""Endpoints do cadastro de atividades (todos exigem login)."""

from fastapi import APIRouter, Depends, Query
from psycopg import Connection

from ..banco import conexao
from ..esquemas import RegistroHistorico
from ..dependencias import usuario_logado
from . import servico
from .esquemas import ApoioAtividades, Atividade, AtividadeEntrada, PaginaAtividades

router = APIRouter(prefix="/api/atividades", tags=["Mobiliário - atividades"])


@router.get("", response_model=PaginaAtividades)
def buscar(
    codigo: str | None = Query(None, max_length=12),
    descricao: str | None = Query(None, max_length=500),
    tipo: str | None = Query(None, description="cnae ou municipal"),
    grupo: int | None = Query(None, ge=1),
    pagina: int = Query(1, ge=1),
    tamanho: int = Query(15, ge=1, le=100),
    conn: Connection = Depends(conexao),
    _: dict = Depends(usuario_logado),
):
    return servico.buscar(conn, codigo, descricao, tipo, grupo, pagina, tamanho)


@router.get("/apoio", response_model=ApoioAtividades)
def apoio(conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return servico.apoio(conn)


@router.get("/{atividade_id}", response_model=Atividade)
def obter(atividade_id: int, conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return servico.obter(conn, atividade_id)


@router.post("", response_model=Atividade, status_code=201)
def criar(entrada: AtividadeEntrada, conn: Connection = Depends(conexao), usuario: dict = Depends(usuario_logado)):
    return servico.criar(conn, entrada.model_dump(), usuario["usua_login"])


@router.put("/{atividade_id}", response_model=Atividade)
def alterar(atividade_id: int, entrada: AtividadeEntrada, conn: Connection = Depends(conexao),
            usuario: dict = Depends(usuario_logado)):
    return servico.alterar(conn, atividade_id, entrada.model_dump(), usuario["usua_login"])


@router.delete("/{atividade_id}", status_code=204)
def excluir(atividade_id: int, conn: Connection = Depends(conexao), usuario: dict = Depends(usuario_logado)):
    servico.excluir(conn, atividade_id, usuario["usua_login"])


@router.get("/{atividade_id}/historico", response_model=list[RegistroHistorico])
def historico(atividade_id: int, conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return servico.historico(conn, atividade_id)
