"""Casos de referência ("golden") de CPF e CNPJ.

Os mesmos documentos estão no 02_seed.sql, para comparar o resultado do
Python, do Postgres e do PACK_SIRF do Oracle.
"""

import pytest

from app import documentos as d


@pytest.mark.parametrize("cpf", ["52998224725", "11144477735"])
def test_cpf_valido(cpf):
    assert d.cpf_valido(cpf)


@pytest.mark.parametrize("cpf", [
    "52998224724",      # dígito errado
    "11111111111",      # todos iguais
    "5299822472",       # 10 dígitos
    "529982247250",     # 12 dígitos
    "5299822472A",      # letra
    "",
    None,
])
def test_cpf_invalido(cpf):
    assert not d.cpf_valido(cpf)


@pytest.mark.parametrize("cnpj", [
    "11222333000181",   # numérico
    "12ABC34501DE35",   # alfanumérico, exemplo da Receita Federal
])
def test_cnpj_valido(cnpj):
    assert d.cnpj_valido(cnpj)


@pytest.mark.parametrize("cnpj", [
    "11222333000182",   # dígito errado
    "12ABC34501DE36",   # dígito errado no alfanumérico
    "12ABC34501DE3A",   # dígito verificador com letra
    "12abc34501de35",   # minúsculas não são aceitas sem normalizar
    "00000000000000",
    "1122233300018",
    None,
])
def test_cnpj_invalido(cnpj):
    assert not d.cnpj_valido(cnpj)


def test_normaliza_remove_mascara_e_poe_maiusculas():
    assert d.normaliza("12.abc.345/01de-35") == "12ABC34501DE35"
    assert d.normaliza(" 529.982.247-25 ") == "52998224725"
    assert d.normaliza("  ") is None


def test_calculo_dv_alfanumerico_bate_com_a_receita():
    assert d.cnpj_calcula_dv("12ABC34501DE") == "35"


def test_formata():
    assert d.formata("52998224725") == "529.982.247-25"
    assert d.formata("12ABC34501DE35") == "12.ABC.345/01DE-35"
