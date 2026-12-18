"""Regras do atendimento, sem banco. Testadas em tests/test_atendimento.py."""

from datetime import date
from decimal import ROUND_HALF_UP, Decimal

from .. import documentos

CENTAVO = Decimal("0.01")
VALORES = ("vlr_parcela", "vlr_correcao", "vlr_multa", "vlr_juros", "vlr_honorarios", "vlr_custas", "vlr_total")

# Tributo de parcelamento (as parcelas do acordo têm este tipo)
TRIBUTO_PARCELAMENTO = 41

FASES = {"N": "Normal", "D": "Dívida ativa", "E": "Execução fiscal"}
# Fase "mais grave" do lançamento quando as parcelas estão em fases diferentes
_PESO_FASE = {"N": 0, "D": 1, "E": 2}


def _texto(valor) -> str | None:
    if valor is None:
        return None
    valor = " ".join(str(valor).split())
    return valor or None


def preparar_filtros(cadastro, nome, cpf, cnpj, exercicio, tributo, aviso) -> tuple[dict, dict]:
    """Filtros da pesquisa RF00220. CPF e CNPJ digitados são validados, como no APEX."""
    filtros: dict = {}
    erros: dict[str, str] = {}

    if cadastro is not None:
        filtros["cadastro"] = cadastro
    nome = _texto(nome)
    if nome:
        if len(nome) < 3:
            erros["nome"] = "Digite pelo menos 3 letras do nome."
        else:
            filtros["nome"] = nome

    cpf = documentos.normaliza(cpf)
    if cpf:
        if documentos.cpf_valido(cpf):
            filtros["cpf"] = cpf
        else:
            erros["cpf"] = "CPF inválido."

    cnpj = documentos.normaliza(cnpj)
    if cnpj:
        if cnpj.isdigit() and len(cnpj) < 14:
            cnpj = cnpj.zfill(14)
        if documentos.cnpj_valido(cnpj):
            filtros["cnpj"] = cnpj
        else:
            erros["cnpj"] = "CNPJ inválido."

    if exercicio is not None:
        filtros["exercicio"] = exercicio
    if tributo is not None:
        filtros["tributo"] = tributo
    if aviso is not None:
        filtros["aviso"] = aviso
        if exercicio is None or tributo is None:
            erros["aviso"] = "Para pesquisar pelo aviso, informe também o exercício e o tributo."

    if not filtros and not erros:
        erros["_"] = "Informe pelo menos um campo para pesquisar."
    return filtros, erros


def visivel_no_atendimento(parcela: dict) -> bool:
    """Mesmo filtro do resumo financeiro da RF00221.

    * cota única não aparece (é outra forma de pagar as mesmas parcelas);
    * parcela que entrou num parcelamento some (aparece o acordo no lugar);
    * parcela de parcelamento só aparece se for do acordo em si (tem número de acordo);
    * cancelada ou zerada não aparece.
    """
    if parcela.get("sta_cota_unica") != "N":
        return False
    if parcela.get("status") == "C":
        return False
    if (parcela.get("vlr_parcela") or 0) <= 0:
        return False
    participa = parcela.get("participa_acordo") == "S"
    eh_acordo = parcela.get("acordo_numero") is not None
    if eh_acordo:
        return True
    return not participa and parcela.get("titr_id") != TRIBUTO_PARCELAMENTO


def _soma(parcelas: list[dict], campo: str) -> Decimal:
    return sum((Decimal(p.get(campo) or 0) for p in parcelas), Decimal(0)).quantize(CENTAVO, ROUND_HALF_UP)


def totais(parcelas: list[dict]) -> dict:
    return {campo: _soma(parcelas, campo) for campo in VALORES}


def situacao_lancamento(parcelas: list[dict], data_base: date) -> str:
    """Resumo do lançamento para a tela: suspenso, em dívida ativa, vencido ou a vencer."""
    if any(p.get("status") == "S" for p in parcelas):
        return "Suspenso"
    if any(p.get("fase") == "E" for p in parcelas):
        return "Execução fiscal"
    if any(p.get("fase") == "D" for p in parcelas):
        return "Dívida ativa"
    if any(_data(p.get("dat_vencimento")) < data_base for p in parcelas):
        return "Vencido"
    return "A vencer"


def _data(valor) -> date:
    return valor.date() if hasattr(valor, "date") else valor


def agrupar_por_lancamento(parcelas: list[dict], data_base: date) -> list[dict]:
    """Junta as parcelas visíveis por lançamento (exercício + tributo + aviso), como a RF00221.

    Ordem: exercício mais recente primeiro, depois tributo e aviso; parcelas em ordem de número.
    """
    grupos: dict[tuple, list[dict]] = {}
    for parcela in parcelas:
        if not visivel_no_atendimento(parcela):
            continue
        chave = (parcela["exercicio"], parcela["titr_id"], parcela["num_lancamento"])
        grupos.setdefault(chave, []).append(parcela)

    lancamentos = []
    for (exercicio, titr_id, aviso), itens in grupos.items():
        itens.sort(key=lambda p: p["num_parcela"])
        primeira = itens[0]
        lancamentos.append({
            "lanc_id": primeira.get("lanc_id"),
            "exercicio": int(exercicio),
            "titr_id": int(titr_id),
            "tributo": primeira.get("des_tributo"),
            "aviso": int(aviso),
            "acordo_numero": primeira.get("acordo_numero"),
            "fase": FASES[max((p.get("fase") or "N" for p in itens), key=_PESO_FASE.get)],
            "situacao": situacao_lancamento(itens, data_base),
            "cda": _cda(itens),
            "qtd_parcelas": len(itens),
            **totais(itens),
            "parcelas": [_parcela(p, data_base) for p in itens],
        })
    lancamentos.sort(key=lambda l: (-l["exercicio"], l["titr_id"], l["aviso"]))
    return lancamentos


def _cda(parcelas: list[dict]) -> str | None:
    for p in parcelas:
        if p.get("cda_numero"):
            return f"{int(p['cda_numero'])}/{int(p['cda_ano'])}"
    return None


def _parcela(p: dict, data_base: date) -> dict:
    vencimento = _data(p.get("dat_vencimento"))
    return {
        "id": int(p["id"]),
        "num_parcela": int(p["num_parcela"]),
        "dat_vencimento": vencimento,
        "vencida": vencimento < data_base,
        "fase": FASES.get(p.get("fase"), p.get("fase")),
        "situacao": p.get("situacao"),
        "suspensa": p.get("status") == "S",
        **{campo: Decimal(p.get(campo) or 0).quantize(CENTAVO, ROUND_HALF_UP) for campo in VALORES},
        "vlr_abatimento": Decimal(p.get("tot_abatimento") or 0).quantize(CENTAVO, ROUND_HALF_UP),
    }


def resumo_geral(lancamentos: list[dict], data_base: date) -> dict:
    """Totais do contribuinte: tudo, vencido e a vencer."""
    parcelas = [p for l in lancamentos for p in l["parcelas"]]
    vencidas = [p for p in parcelas if p["vencida"]]
    return {
        "total": _soma(parcelas, "vlr_total"),
        "vencido": _soma(vencidas, "vlr_total"),
        "a_vencer": _soma([p for p in parcelas if not p["vencida"]], "vlr_total"),
        "qtd_lancamentos": len(lancamentos),
        "qtd_parcelas": len(parcelas),
        "qtd_vencidas": len(vencidas),
    }


def selecionar(lancamentos: list[dict], ids: set[int] | None) -> list[dict]:
    """Deixa só as parcelas escolhidas (extrato das selecionadas). Sem escolha, tudo."""
    if not ids:
        return lancamentos
    escolhidos = []
    for lancamento in lancamentos:
        parcelas = [p for p in lancamento["parcelas"] if p["id"] in ids]
        if parcelas:
            escolhidos.append({**lancamento, **totais(parcelas), "qtd_parcelas": len(parcelas), "parcelas": parcelas})
    return escolhidos


def ler_ids(texto: str | None) -> set[int]:
    """'12,15, 20' -> {12, 15, 20}. Ignora o que não for número."""
    if not texto:
        return set()
    return {int(parte) for parte in texto.split(",") if parte.strip().isdigit()}
