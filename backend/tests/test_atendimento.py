"""Regras do atendimento ao contribuinte (sem banco)."""

from datetime import date, datetime
from decimal import Decimal

from app.atendimento import regras

HOJE = date(2026, 12, 18)


def parcela(id, exercicio=2025, titr_id=6, aviso=10, num=1, venc=datetime(2025, 3, 10), fase="N", status="A",
            valor="100", total="150", participa="N", acordo=None, cota="N", tributo="ISSQN FIXO"):
    return {
        "id": id, "exercicio": exercicio, "titr_id": titr_id, "num_lancamento": aviso, "num_parcela": num,
        "dat_vencimento": venc, "fase": fase, "status": status, "participa_acordo": participa,
        "acordo_numero": acordo, "sta_cota_unica": cota, "des_tributo": tributo, "lanc_id": 1000 + aviso,
        "situacao": "Parcela em Aberto", "vlr_parcela": Decimal(valor), "vlr_correcao": Decimal("10"),
        "vlr_multa": Decimal("2"), "vlr_juros": Decimal(total) - Decimal(valor) - 12,
        "vlr_honorarios": Decimal(0), "vlr_custas": None, "vlr_total": Decimal(total), "tot_abatimento": None,
        "cda_numero": None, "cda_ano": None,
    }


# ---------------------------------------------------------------- filtros da pesquisa
def test_pesquisa_sem_filtro_pede_um_campo():
    _, erros = regras.preparar_filtros(None, None, None, None, None, None, None)
    assert "_" in erros


def test_cpf_invalido_e_cnpj_alfanumerico_valido():
    filtros, erros = regras.preparar_filtros(None, None, "111.111.111-11", "12.ABC.345/01DE-35", None, None, None)
    assert erros == {"cpf": "CPF inválido."}
    assert filtros["cnpj"] == "12ABC34501DE35"


def test_cnpj_numerico_com_mascara():
    filtros, erros = regras.preparar_filtros(None, None, None, "11.222.333/0001-81", None, None, None)
    assert not erros and filtros == {"cnpj": "11222333000181"}


def test_nome_curto_demais():
    _, erros = regras.preparar_filtros(None, "ab", None, None, None, None, None)
    assert "nome" in erros


def test_aviso_exige_exercicio_e_tributo():
    _, erros = regras.preparar_filtros(None, None, None, None, None, None, 15)
    assert "aviso" in erros
    filtros, erros = regras.preparar_filtros(None, None, None, None, 2025, 6, 15)
    assert not erros and filtros == {"exercicio": 2025, "tributo": 6, "aviso": 15}


# ---------------------------------------------------------------- o que aparece na RF00221
def test_esconde_cota_unica_origem_de_acordo_e_cancelada():
    assert not regras.visivel_no_atendimento(parcela(1, cota="S"))
    assert not regras.visivel_no_atendimento(parcela(2, participa="S"))
    assert not regras.visivel_no_atendimento(parcela(3, status="C"))
    assert not regras.visivel_no_atendimento(parcela(4, valor="0"))
    assert regras.visivel_no_atendimento(parcela(5))


def test_parcela_do_acordo_aparece_e_parcela_41_sem_numero_nao():
    assert regras.visivel_no_atendimento(parcela(1, titr_id=41, acordo=7))
    assert not regras.visivel_no_atendimento(parcela(2, titr_id=41, acordo=None))


# ---------------------------------------------------------------- agrupamento e totais
def test_agrupa_por_lancamento_e_soma():
    lancamentos = regras.agrupar_por_lancamento([
        parcela(1, num=2, total="150.005"), parcela(2, num=1, total="149.995"),
        parcela(3, exercicio=2026, aviso=11, venc=datetime(2027, 3, 10), total="100"),
        parcela(4, participa="S"),
    ], HOJE)
    assert [(l["exercicio"], l["aviso"]) for l in lancamentos] == [(2026, 11), (2025, 10)]
    antigo = lancamentos[1]
    assert [p["num_parcela"] for p in antigo["parcelas"]] == [1, 2]
    assert antigo["qtd_parcelas"] == 2
    assert antigo["vlr_total"] == Decimal("300.00")
    assert antigo["situacao"] == "Vencido"
    assert lancamentos[0]["situacao"] == "A vencer"


def test_fase_mais_grave_do_lancamento():
    lancamentos = regras.agrupar_por_lancamento([parcela(1, fase="N"), parcela(2, num=2, fase="D")], HOJE)
    assert lancamentos[0]["fase"] == "Dívida ativa"
    assert lancamentos[0]["situacao"] == "Dívida ativa"


def test_suspenso_vem_antes_de_tudo():
    lancamentos = regras.agrupar_por_lancamento([parcela(1, fase="D", status="S")], HOJE)
    assert lancamentos[0]["situacao"] == "Suspenso"


def test_resumo_separa_vencido_e_a_vencer():
    lancamentos = regras.agrupar_por_lancamento([
        parcela(1, total="200"), parcela(2, aviso=11, venc=datetime(2027, 1, 10), total="50"),
    ], HOJE)
    resumo = regras.resumo_geral(lancamentos, HOJE)
    assert resumo["total"] == Decimal("250.00")
    assert resumo["vencido"] == Decimal("200.00")
    assert resumo["a_vencer"] == Decimal("50.00")
    assert resumo["qtd_vencidas"] == 1


def test_selecionar_parcelas_refaz_totais():
    lancamentos = regras.agrupar_por_lancamento([parcela(1), parcela(2, num=2), parcela(3, aviso=11)], HOJE)
    escolhidos = regras.selecionar(lancamentos, {2})
    assert len(escolhidos) == 1
    assert escolhidos[0]["qtd_parcelas"] == 1
    assert escolhidos[0]["vlr_total"] == Decimal("150.00")
    assert regras.selecionar(lancamentos, set()) is lancamentos


def test_ler_ids():
    assert regras.ler_ids("12, 15,x,,20") == {12, 15, 20}
    assert regras.ler_ids(None) == set()
