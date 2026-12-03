"""Regras de CPF e CNPJ (numérico e alfanumérico).

Porte do PACK_SIRF.FNC_VALIDA_CGCCPF do Oracle e das funções sirf.cpf_valido /
sirf.cnpj_valido do Postgres. Este módulo não depende de banco nem de framework,
por isso é testado isoladamente (tests/test_documentos.py).

CNPJ alfanumérico (IN RFB 2229/2024): cada caractere vale ASCII - 48
(0-9 continuam 0-9; A=17 ... Z=42), com os mesmos pesos do CNPJ numérico.
Os dois dígitos verificadores são sempre numéricos.
"""

import re

_PESOS_CNPJ_1 = (5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2)
_PESOS_CNPJ_2 = (6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2)


def normaliza(documento: str | None) -> str | None:
    """Remove máscara e espaços e passa para maiúsculas. Vazio vira None."""
    if documento is None:
        return None
    limpo = re.sub(r"[^0-9A-Za-z]", "", documento).upper()
    return limpo or None


def _digito(soma: int) -> int:
    resto = soma % 11
    return 0 if resto < 2 else 11 - resto


def cpf_calcula_dv(base: str) -> str:
    """Recebe os 9 primeiros dígitos e devolve os 2 dígitos verificadores."""
    if not re.fullmatch(r"\d{9}", base):
        raise ValueError("A base do CPF deve ter 9 dígitos")
    dv1 = _digito(sum(int(c) * p for c, p in zip(base, range(10, 1, -1))))
    dv2 = _digito(sum(int(c) * p for c, p in zip(base + str(dv1), range(11, 1, -1))))
    return f"{dv1}{dv2}"


def cpf_valido(cpf: str | None) -> bool:
    if not cpf or not re.fullmatch(r"\d{11}", cpf):
        return False
    if len(set(cpf)) == 1:  # 000.000.000-00, 111.111.111-11...
        return False
    return cpf[9:] == cpf_calcula_dv(cpf[:9])


def _valor_cnpj(caractere: str) -> int:
    return ord(caractere) - 48


def cnpj_calcula_dv(base: str) -> str:
    """Recebe os 12 primeiros caracteres (números ou letras) e devolve os 2 DVs."""
    base = base.upper()
    if not re.fullmatch(r"[0-9A-Z]{12}", base):
        raise ValueError("A base do CNPJ deve ter 12 letras ou números")
    dv1 = _digito(sum(_valor_cnpj(c) * p for c, p in zip(base, _PESOS_CNPJ_1)))
    dv2 = _digito(sum(_valor_cnpj(c) * p for c, p in zip(base + str(dv1), _PESOS_CNPJ_2)))
    return f"{dv1}{dv2}"


def cnpj_valido(cnpj: str | None) -> bool:
    if not cnpj or not re.fullmatch(r"[0-9A-Z]{12}\d{2}", cnpj):
        return False
    if re.fullmatch(r"(\d)\1{13}", cnpj):
        return False
    return cnpj[12:] == cnpj_calcula_dv(cnpj[:12])


def cnpj_alfanumerico(cnpj: str | None) -> bool:
    return bool(cnpj) and bool(re.search(r"[A-Z]", cnpj))


def formata(documento: str | None) -> str | None:
    """CPF 999.999.999-99 / CNPJ XX.XXX.XXX/XXXX-99. Outros tamanhos voltam como vieram."""
    if not documento:
        return documento
    if len(documento) == 11:
        return f"{documento[:3]}.{documento[3:6]}.{documento[6:9]}-{documento[9:]}"
    if len(documento) == 14:
        return f"{documento[:2]}.{documento[2:5]}.{documento[5:8]}/{documento[8:12]}-{documento[12:]}"
    return documento
