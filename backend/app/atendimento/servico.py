"""Casos de uso do atendimento: juntam regras e repositório."""

import math
from datetime import date

from psycopg import Connection

from ..servico import ErroNegocio, NaoEncontrado
from . import extrato, jasper, regras, repositorio

# Data de cálculo aceita (a tela RF00221 deixa escolher a data)
_DATA_MINIMA = date(2000, 1, 1)
_DATA_MAXIMA = date(2099, 12, 31)


def buscar(conn: Connection, cadastro, nome, cpf, cnpj, exercicio, tributo, aviso,
           pagina: int, tamanho: int) -> dict:
    filtros, erros = regras.preparar_filtros(cadastro, nome, cpf, cnpj, exercicio, tributo, aviso)
    if erros:
        raise ErroNegocio(erros.pop("_", None) or "Confira os filtros destacados.", erros)
    itens, total = repositorio.buscar(conn, filtros, tamanho, (pagina - 1) * tamanho)
    return {"itens": itens, "total": total, "pagina": pagina, "tamanho": tamanho,
            "paginas": max(1, math.ceil(total / tamanho))}


def tributos(conn: Connection) -> list[dict]:
    return repositorio.tributos(conn)


def _cadastro(conn: Connection, cuni_id: int) -> dict:
    cadastro = repositorio.obter_cadastro(conn, cuni_id)
    if not cadastro:
        raise NaoEncontrado(f"Cadastro {cuni_id} não encontrado.")
    return cadastro


def _validar_data(data_base: date | None) -> date:
    data_base = data_base or date.today()
    if not _DATA_MINIMA <= data_base <= _DATA_MAXIMA:
        raise ErroNegocio("Data de cálculo fora do intervalo aceito.", {"data": "Data inválida."})
    return data_base


def debitos(conn: Connection, cuni_id: int, data_base: date | None) -> dict:
    """RF00221: débitos do contribuinte agrupados por lançamento."""
    cadastro = _cadastro(conn, cuni_id)
    data_base = _validar_data(data_base)
    lancamentos = regras.agrupar_por_lancamento(repositorio.debitos(conn, cuni_id, data_base), data_base)
    return {"cadastro": cadastro, "data_base": data_base,
            "resumo": regras.resumo_geral(lancamentos, data_base), "lancamentos": lancamentos}


def extrato_pdf(conn: Connection, cuni_id: int, data_base: date | None, parcelas: str | None,
                emitido_por: str) -> tuple[bytes, str, str]:
    """Extrato de débitos em PDF. Só as parcelas escolhidas, se houver.

    Usa o relatório Jasper RF0022103 (serviço servicos/relatorios) quando ele está configurado;
    se não estiver ou falhar, gera o PDF aqui mesmo. Devolve (pdf, nome do arquivo, quem gerou).
    """
    dados = debitos(conn, cuni_id, data_base)
    escolhidas = regras.ler_ids(parcelas)
    lancamentos = regras.selecionar(dados["lancamentos"], escolhidas)
    if escolhidas and not lancamentos:
        raise ErroNegocio("As parcelas escolhidas não estão mais em aberto. Atualize a tela.")
    nome = f"extrato-{dados['cadastro']['inscricao']}-{dados['data_base']:%Y%m%d}.pdf"

    ids = [p["id"] for l in lancamentos for p in l["parcelas"]] if escolhidas else None
    conteudo = jasper.extrato(cuni_id, dados["data_base"], emitido_por, ids)
    if conteudo:
        return conteudo, nome, "jasper"

    conteudo = extrato.gerar(dados["cadastro"], dados["data_base"], lancamentos,
                             regras.resumo_geral(lancamentos, dados["data_base"]), emitido_por,
                             selecionadas=bool(escolhidas))
    return conteudo, nome, "api"


def lancamento(conn: Connection, lanc_id: int) -> dict:
    """RF00115: detalhe de um lançamento."""
    cabecalho = repositorio.lancamento(conn, lanc_id)
    if not cabecalho:
        raise NaoEncontrado(f"Lançamento {lanc_id} não encontrado.")
    parcelas = repositorio.parcelas_do_lancamento(conn, lanc_id)
    return {
        **cabecalho,
        "cadastro": repositorio.obter_cadastro(conn, cabecalho["cuni_id"]),
        "parcelas": [_parcela_lancamento(p) for p in parcelas],
        "rubricas": repositorio.rubricas_do_lancamento(conn, lanc_id),
        "pagamentos": [
            {"num_parcela": p["num_parcela"], "data_pagto": p["data_pagto"], "vlr_pagamento": p["vlr_pagamento"],
             "bdam_numero": p["bdam_numero"], "situacao": p["situacao"]}
            for p in parcelas if p["status"] == "P"
        ],
        "origens": repositorio.origens_do_acordo(conn, lanc_id),
    }


def _parcela_lancamento(p: dict) -> dict:
    return {
        **p,
        "cota_unica": p["sta_cota_unica"] == "S",
        "fase": regras.FASES.get(p["fase"], p["fase"]),
        "cda": f"{p['cda_numero']}/{p['cda_ano']}" if p["cda_numero"] else None,
        "processo_judicial": p["jud_tj_numero"],
        "protesto": p["prot_numero"],
    }
