from decimal import Decimal

from app.atividades import regras


def _base(**extra):
    return {"ativ_des_atividade": "  Serviço   de limpeza ", "ativ_perm_fora_munic": "N", **extra}


def test_normaliza_textos_e_codigo():
    dados, erros = regras.preparar(_base(ativ_cod_atividade="8121-4/00", cod_servico=" 7.10 "))
    assert erros == {}
    assert dados["ativ_cod_atividade"] == "8121400"
    assert dados["ativ_des_atividade"] == "Serviço de limpeza"
    assert dados["cod_servico"] == "7.10"


def test_codigo_vazio_fica_para_o_sistema_gerar():
    dados, erros = regras.preparar(_base(ativ_cod_atividade="  "))
    assert erros == {}
    assert dados["ativ_cod_atividade"] is None


def test_codigo_invalido():
    _, erros = regras.preparar(_base(ativ_cod_atividade="12A4"))
    assert "ativ_cod_atividade" in erros
    _, erros = regras.preparar(_base(ativ_cod_atividade="1234567890"))
    assert "ativ_cod_atividade" in erros


def test_obrigatorios():
    _, erros = regras.preparar({})
    assert set(erros) == {"ativ_des_atividade", "ativ_perm_fora_munic"}


def test_aliquota_e_valores():
    _, erros = regras.preparar(_base(cara_aliquota=Decimal("100.5"), cara_valor=Decimal("-1")))
    assert set(erros) == {"cara_aliquota", "cara_valor"}
    _, erros = regras.preparar(_base(cara_aliquota=Decimal("5"), cara_valor=Decimal("0")))
    assert erros == {}


def test_taxa_transporte_so_na_4923001():
    dados, _ = regras.preparar(_base(ativ_cod_atividade="4923001", taxa_transporte=Decimal("12.50")))
    assert dados["taxa_transporte"] == Decimal("12.50")
    dados, _ = regras.preparar(_base(ativ_cod_atividade="4923002", taxa_transporte=Decimal("12.50")))
    assert dados["taxa_transporte"] is None


def test_filtros():
    filtros, erros = regras.preparar_filtros("49.23", " transporte ", "cnae", 3)
    assert erros == {}
    assert filtros == {"codigo": "4923", "descricao": "transporte", "tipo": "cnae", "grupo": 3}
    _, erros = regras.preparar_filtros("abc", None, "outro", None)
    assert set(erros) == {"codigo", "tipo"}
