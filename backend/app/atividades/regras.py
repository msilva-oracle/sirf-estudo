"""Regras do cadastro de atividades (página RF00161).

No APEX ficavam no processo "Get PK", na ação dinâmica "Mosttra_Transporte",
no processo "salva servico" e nas validações de exclusão. Aqui ficam juntas e
não dependem de banco.
"""

import re
from decimal import Decimal

# Única atividade que usa o "Valor Transporte" (ação dinâmica Mosttra_Transporte)
ATIVIDADE_TRANSPORTE = "4923001"

CAMPOS = (
    "ativ_cod_atividade", "ativ_des_atividade", "grat_id", "cod_servico", "ativ_perm_fora_munic",
    "cara_aliquota", "cara_valor", "cara_sta_classificacao", "cara_sta_incidencia", "taxa_transporte",
)


def _texto(valor):
    if isinstance(valor, str):
        valor = re.sub(r"\s+", " ", valor).strip()
        return valor or None
    return valor


def preparar(dados: dict) -> tuple[dict, dict]:
    """Normaliza e confere os dados da ficha. Devolve (dados, erros {campo: mensagem}).

    O que depende do banco (grupo existe, código repetido, domínios, serviço) fica no serviço.
    """
    d = {campo: _texto(dados.get(campo)) for campo in CAMPOS}
    erros: dict[str, str] = {}

    codigo = d["ativ_cod_atividade"]
    if codigo is not None:
        codigo = codigo.replace(".", "").replace("-", "").replace("/", "").replace(" ", "")
        if not codigo.isdigit():
            erros["ativ_cod_atividade"] = "O código tem só números."
        elif len(codigo) > 9:
            erros["ativ_cod_atividade"] = "Use no máximo 9 dígitos."
        d["ativ_cod_atividade"] = codigo
    # Código vazio = o sistema gera o próximo (como o "Get PK" do APEX), mas só na inclusão

    if not d["ativ_des_atividade"]:
        erros["ativ_des_atividade"] = "Informe a descrição."

    if d["ativ_perm_fora_munic"] not in ("S", "N"):
        erros["ativ_perm_fora_munic"] = "Informe se permite tributação fora do município."

    aliquota = d["cara_aliquota"]
    if aliquota is not None and not (Decimal(0) <= Decimal(str(aliquota)) <= Decimal(100)):
        erros["cara_aliquota"] = "A alíquota fica entre 0 e 100."

    for campo in ("cara_valor", "taxa_transporte"):
        if d[campo] is not None and Decimal(str(d[campo])) < 0:
            erros[campo] = "O valor não pode ser negativo."

    # O campo só aparece para a atividade 4923001; nas outras ele não é gravado
    if d["ativ_cod_atividade"] != ATIVIDADE_TRANSPORTE:
        d["taxa_transporte"] = None

    if d["cod_servico"]:
        d["cod_servico"] = d["cod_servico"].replace(" ", "")

    return d, erros


def preparar_filtros(codigo, descricao, tipo, grupo) -> tuple[dict, dict]:
    filtros, erros = {}, {}
    if codigo and codigo.strip():
        limpo = re.sub(r"[.\-/\s]", "", codigo)
        if not limpo.isdigit():
            erros["codigo"] = "O código tem só números."
        else:
            filtros["codigo"] = limpo
    if descricao and descricao.strip():
        filtros["descricao"] = descricao.strip()
    if tipo:
        if tipo not in ("cnae", "municipal"):
            erros["tipo"] = "Tipo inválido."
        else:
            filtros["tipo"] = tipo
    if grupo:
        filtros["grupo"] = grupo
    return filtros, erros
