"""Casos de uso do cadastro de atividades."""

import math

from psycopg import Connection

from .. import repositorio as repositorio_geral
from ..servico import ErroNegocio, NaoEncontrado
from . import regras, repositorio


class EmUso(ErroNegocio):
    status = 409


def apoio(conn: Connection) -> dict:
    """Listas de valores da ficha (LOVs da página 161)."""
    return {
        "grupos": repositorio.grupos(conn),
        "servicos": repositorio.servicos(conn),
        "classificacoes": repositorio.dominio(conn, "IL_ATIVIDADES", "CARA_STA_CLASSIFICACAO"),
        "incidencias": repositorio.dominio(conn, "IL_ATIVIDADES", "CARA_STA_INCIDENCIA"),
    }


def buscar(conn: Connection, codigo, descricao, tipo, grupo, pagina: int, tamanho: int) -> dict:
    filtros, erros = regras.preparar_filtros(codigo, descricao, tipo, grupo)
    if erros:
        raise ErroNegocio("Confira os filtros destacados.", erros)
    itens, total = repositorio.buscar(conn, filtros, tamanho, (pagina - 1) * tamanho)
    return {"itens": itens, "total": total, "pagina": pagina, "tamanho": tamanho,
            "paginas": max(1, math.ceil(total / tamanho))}


def obter(conn: Connection, atividade_id: int) -> dict:
    atividade = repositorio.obter(conn, atividade_id)
    if not atividade:
        raise NaoEncontrado(f"Atividade {atividade_id} não encontrada.")
    return atividade


def _conferir_no_banco(conn: Connection, d: dict, atividade_id: int | None) -> dict:
    erros = {}
    if d["ativ_cod_atividade"]:
        existente = repositorio.id_pelo_codigo(conn, d["ativ_cod_atividade"], atividade_id)
        if existente:
            erros["ativ_cod_atividade"] = "Já existe uma atividade com este código."
    if d["grat_id"] is not None and not repositorio.grupo_existe(conn, d["grat_id"]):
        erros["grat_id"] = "Grupo não encontrado."
    for campo, coluna in (("cara_sta_classificacao", "CARA_STA_CLASSIFICACAO"),
                          ("cara_sta_incidencia", "CARA_STA_INCIDENCIA")):
        validos = {v["valor"] for v in repositorio.dominio(conn, "IL_ATIVIDADES", coluna)}
        if d[campo] is not None and d[campo] not in validos:
            erros[campo] = "Escolha uma opção da lista."
    return erros


def _resolver_servico(conn: Connection, d: dict) -> int | None:
    """Processo "salva servico" da página 161.

    O código do serviço (item da LC 116) é digitado. Se já existe na lista, a atividade
    aponta para ele; se não existe, entra na lista com a descrição e a alíquota da atividade.
    (No APEX a busca era pelo id escondido, não pelo código: com o id vazio ele criava
    o mesmo serviço de novo a cada gravação.)
    """
    codigo = d["cod_servico"]
    if not codigo:
        return None
    return (repositorio.servico_pelo_codigo(conn, codigo)
            or repositorio.inserir_servico(conn, codigo, d["ativ_des_atividade"], d["cara_aliquota"]))


def _gravavel(d: dict, svtb_id: int | None) -> dict:
    dados = {c: d[c] for c in repositorio.CAMPOS_GRAVAVEIS if c in d}
    dados["svtb_id"] = svtb_id
    return dados


def criar(conn: Connection, entrada: dict, login: str) -> dict:
    d, erros = regras.preparar(entrada)
    erros |= _conferir_no_banco(conn, d, None)
    if erros:
        raise ErroNegocio("Confira os campos destacados.", erros)
    repositorio_geral.definir_usuario(conn, login)
    if not d["ativ_cod_atividade"]:
        d["ativ_cod_atividade"] = repositorio.proximo_codigo(conn)
    novo_id = repositorio.inserir(conn, _gravavel(d, _resolver_servico(conn, d)))
    return repositorio.obter(conn, novo_id)


def alterar(conn: Connection, atividade_id: int, entrada: dict, login: str) -> dict:
    obter(conn, atividade_id)
    d, erros = regras.preparar(entrada)
    if not d["ativ_cod_atividade"]:
        erros["ativ_cod_atividade"] = "Informe o código."
    erros |= _conferir_no_banco(conn, d, atividade_id)
    if erros:
        raise ErroNegocio("Confira os campos destacados.", erros)
    repositorio_geral.definir_usuario(conn, login)
    repositorio.atualizar(conn, atividade_id, _gravavel(d, _resolver_servico(conn, d)))
    return repositorio.obter(conn, atividade_id)


def excluir(conn: Connection, atividade_id: int, login: str) -> None:
    """Validações de exclusão da página 161, com uma mensagem só listando o que impede."""
    obter(conn, atividade_id)
    v = repositorio.vinculos(conn, atividade_id)
    motivos = []
    if v["principal"]:
        motivos.append(f"é a atividade principal de {v['principal']} contribuinte(s)")
    if v["contribuintes"]:
        motivos.append(f"está ligada a {v['contribuintes']} contribuinte(s)")
    if v["subatividades"]:
        motivos.append(f"tem {v['subatividades']} subatividade(s)")
    if motivos:
        raise EmUso("Exclusão não permitida: a atividade " + " e ".join(motivos) + ".")
    repositorio_geral.definir_usuario(conn, login)
    repositorio.excluir(conn, atividade_id)


def historico(conn: Connection, atividade_id: int) -> list[dict]:
    obter(conn, atividade_id)
    return repositorio.historico(conn, atividade_id)
