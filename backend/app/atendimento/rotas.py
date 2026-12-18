"""Endpoints do atendimento ao contribuinte (todos exigem login e só leem dados)."""

from datetime import date
from urllib.parse import quote

from fastapi import APIRouter, Depends, Query
from fastapi.responses import Response
from psycopg import Connection

from ..banco import conexao
from ..dependencias import usuario_logado
from . import servico
from .esquemas import Debitos, Lancamento, PaginaCadastros, Tributo

router = APIRouter(prefix="/api/atendimento", tags=["Atendimento ao contribuinte"])


@router.get("/cadastros", response_model=PaginaCadastros)
def buscar(
    cadastro: int | None = Query(None, ge=1, description="Nº do cadastro geral ou inscrição"),
    nome: str | None = Query(None, max_length=250),
    cpf: str | None = Query(None, max_length=20),
    cnpj: str | None = Query(None, max_length=20),
    exercicio: int | None = Query(None, ge=1900, le=2100),
    tributo: int | None = Query(None, ge=1),
    aviso: int | None = Query(None, ge=1),
    pagina: int = Query(1, ge=1),
    tamanho: int = Query(15, ge=1, le=100),
    conn: Connection = Depends(conexao),
    _: dict = Depends(usuario_logado),
):
    """RF00220 - pesquisa do contribuinte."""
    return servico.buscar(conn, cadastro, nome, cpf, cnpj, exercicio, tributo, aviso, pagina, tamanho)


@router.get("/tributos", response_model=list[Tributo])
def tributos(conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    return servico.tributos(conn)


@router.get("/cadastros/{cuni_id}/debitos", response_model=Debitos)
def debitos(cuni_id: int, data: date | None = Query(None, description="Data de cálculo (padrão: hoje)"),
            conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    """RF00221 - débitos do contribuinte, por lançamento, calculados na data."""
    return servico.debitos(conn, cuni_id, data)


@router.get("/cadastros/{cuni_id}/extrato.pdf", response_class=Response,
            responses={200: {"content": {"application/pdf": {}}}})
def extrato(cuni_id: int, data: date | None = Query(None),
            parcelas: str | None = Query(None, max_length=4000, description="Ids das parcelas, separados por vírgula"),
            conn: Connection = Depends(conexao), usuario: dict = Depends(usuario_logado)):
    """Extrato de débitos em PDF (todas as parcelas em aberto ou só as escolhidas)."""
    conteudo, nome, gerador = servico.extrato_pdf(conn, cuni_id, data, parcelas, usuario["usua_login"])
    return Response(conteudo, media_type="application/pdf",
                    headers={"Content-Disposition": f"inline; filename*=UTF-8''{quote(nome)}",
                             "Cache-Control": "no-store",
                             "X-Gerado-Por": gerador})  # jasper ou api (PDF próprio, quando o Jasper falha)


@router.get("/lancamentos/{lanc_id}", response_model=Lancamento)
def lancamento(lanc_id: int, conn: Connection = Depends(conexao), _: dict = Depends(usuario_logado)):
    """RF00115 - detalhe do lançamento."""
    return servico.lancamento(conn, lanc_id)
