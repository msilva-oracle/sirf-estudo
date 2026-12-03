"""Regras de negócio do cadastro de Pessoas (páginas RF00016 e RF00017 do APEX).

No APEX elas ficavam espalhadas em validações, ações dinâmicas, processos e na
PACK_SIRF. Aqui ficam juntas, sem depender de banco nem de framework, e são
testadas em tests/test_regras.py.
"""

import re
from datetime import date

from . import documentos

UFS = (
    "AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS", "MT", "PA",
    "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO",
)

# Processo "TRATA CAMPOS" da página 17: nomes gravados em maiúsculas
_MAIUSCULAS = ("pess_nom_pessoa", "pess_nom_fantasia", "pess_nom_orgao", "cara_orgao_competente")

_TELEFONES = ("cara_tel_celular", "cara_tel_residencial", "cara_tel_comercial", "cara_tel_contato")

_NAO_NEGATIVOS = ("cara_cod_anterior", "cara_qtd_imoveis", "cara_qtd_empresas", "cara_nu_ord_classe")


def _texto(valor):
    if isinstance(valor, str):
        valor = valor.strip()
        return valor or None
    return valor


def preparar(dados: dict) -> tuple[dict, dict]:
    """Normaliza os dados e aplica as regras. Devolve (dados, erros {campo: mensagem})."""
    d = {campo: _texto(valor) for campo, valor in dados.items()}
    erros: dict[str, str] = {}

    tipo = d.get("pess_tip_pessoa")
    if tipo not in ("F", "J"):
        erros["pess_tip_pessoa"] = "Escolha o tipo de pessoa."

    if not d.get("pess_nom_pessoa"):
        erros["pess_nom_pessoa"] = "Informe o nome." if tipo != "J" else "Informe a razão social."

    for campo in _MAIUSCULAS:
        if d.get(campo):
            d[campo] = d[campo].upper()

    # Ação dinâmica TIPO_PESSOA: física usa só CPF, jurídica usa só CNPJ
    d["pess_num_cpf"] = documentos.normaliza(d.get("pess_num_cpf")) if tipo != "J" else None
    d["pess_num_cgc"] = documentos.normaliza(d.get("pess_num_cgc")) if tipo != "F" else None

    # No APEX o dígito só era conferido no navegador; agora o servidor confere sempre
    if tipo == "F":
        if not d["pess_num_cpf"]:
            erros["pess_num_cpf"] = "CPF obrigatório para pessoa física."
        elif not documentos.cpf_valido(d["pess_num_cpf"]):
            erros["pess_num_cpf"] = "CPF inválido. Confira os números."
    if tipo == "J":
        if not d["pess_num_cgc"]:
            erros["pess_num_cgc"] = "CNPJ obrigatório para pessoa jurídica."
        elif not documentos.cnpj_valido(d["pess_num_cgc"]):
            erros["pess_num_cgc"] = "CNPJ inválido. Confira as letras e os números."

    if d.get("pess_nom_uf"):
        d["pess_nom_uf"] = d["pess_nom_uf"].upper()
        if d["pess_nom_uf"] not in UFS:
            erros["pess_nom_uf"] = "UF inválida."

    if d.get("sta_servidor") not in (None, "S", "N"):
        erros["sta_servidor"] = "Use Sim ou Não."

    for campo in _TELEFONES:
        if d.get(campo):
            d[campo] = re.sub(r"\D", "", d[campo])
            if len(d[campo]) not in (10, 11):
                erros[campo] = "Use DDD + número (10 ou 11 dígitos)."

    if d.get("cara_email"):
        d["cara_email"] = d["cara_email"].lower()
        if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", d["cara_email"]):
            erros["cara_email"] = "E-mail inválido."

    data_orgao = d.get("cara_dat_orgao")
    if isinstance(data_orgao, date) and data_orgao > date.today():
        erros["cara_dat_orgao"] = "A data não pode ser futura."

    for campo in _NAO_NEGATIVOS:
        valor = d.get(campo)
        if valor is not None and valor < 0:
            erros[campo] = "Não pode ser negativo."

    return d, erros


def preparar_filtros(codigo, nome, cpf, cnpj) -> tuple[dict, dict]:
    """Filtros da página RF00016. Como no APEX, CPF/CNPJ digitados são validados."""
    filtros: dict = {}
    erros: dict[str, str] = {}

    if codigo is not None:
        filtros["id"] = codigo
    if _texto(nome):
        filtros["nome"] = _texto(nome)

    cpf = documentos.normaliza(cpf)
    if cpf:
        if documentos.cpf_valido(cpf):
            filtros["cpf"] = cpf
        else:
            erros["cpf"] = "CPF inválido."

    cnpj = documentos.normaliza(cnpj)
    if cnpj:
        if cnpj.isdigit() and len(cnpj) < 14:
            cnpj = cnpj.zfill(14)  # mesmo LPAD(..., 14, '0') da consulta do APEX
        if documentos.cnpj_valido(cnpj):
            filtros["cnpj"] = cnpj
        else:
            erros["cnpj"] = "CNPJ inválido."

    return filtros, erros
