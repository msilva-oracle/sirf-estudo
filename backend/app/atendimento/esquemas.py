"""Contrato da API do atendimento com a tela."""

from datetime import date
from decimal import Decimal

from pydantic import BaseModel


class Cadastro(BaseModel):
    cuni_id: int
    inscricao: str
    tipo: str
    nome: str | None
    fantasia: str | None
    tipo_pessoa: str | None
    cpf: str | None
    cnpj: str | None
    situacao: str
    ressalvas: str | None


class PaginaCadastros(BaseModel):
    itens: list[Cadastro]
    total: int
    pagina: int
    tamanho: int
    paginas: int


class Tributo(BaseModel):
    id: int
    descricao: str


class Valores(BaseModel):
    vlr_parcela: Decimal
    vlr_correcao: Decimal
    vlr_multa: Decimal
    vlr_juros: Decimal
    vlr_honorarios: Decimal
    vlr_custas: Decimal
    vlr_total: Decimal


class ParcelaDebito(Valores):
    id: int
    num_parcela: int
    dat_vencimento: date
    vencida: bool
    fase: str
    situacao: str | None
    suspensa: bool
    vlr_abatimento: Decimal


class LancamentoDebito(Valores):
    lanc_id: int | None
    exercicio: int
    titr_id: int
    tributo: str | None
    aviso: int
    acordo_numero: int | None
    fase: str
    situacao: str
    cda: str | None
    qtd_parcelas: int
    parcelas: list[ParcelaDebito]


class Resumo(BaseModel):
    total: Decimal
    vencido: Decimal
    a_vencer: Decimal
    qtd_lancamentos: int
    qtd_parcelas: int
    qtd_vencidas: int


class Debitos(BaseModel):
    cadastro: Cadastro
    data_base: date
    resumo: Resumo
    lancamentos: list[LancamentoDebito]


class ParcelaLancamento(BaseModel):
    id: int
    num_parcela: int
    cota_unica: bool
    fase: str
    status: str
    situacao: str
    dat_vencimento: date
    vlr_parcela_original: Decimal
    vlr_parcela: Decimal
    vlr_pagamento: Decimal
    data_pagto: date | None
    bdam_numero: int | None
    cda: str | None
    processo_judicial: str | None
    protesto: str | None
    nosso_numero: str | None
    acordo_lanc_id: int | None
    acordo_destino: int | None


class Rubrica(BaseModel):
    codigo: int
    descricao: str
    valor: Decimal


class Origem(BaseModel):
    inscricao: str | None
    exercicio: int
    tributo: str
    aviso: int
    num_parcela: int
    vlr_parcela: Decimal
    lanc_id: int | None


class Pagamento(BaseModel):
    num_parcela: int
    data_pagto: date | None
    vlr_pagamento: Decimal
    bdam_numero: int | None
    situacao: str


class Lancamento(BaseModel):
    lanc_id: int
    cuni_id: int
    cadastro: Cadastro | None
    exercicio: int
    titr_id: int
    tributo: str
    aviso: int
    dat_lancamento: date
    vlr_lancamento: Decimal
    tot_parcelas: int
    acordo_numero: int | None
    parcelas: list[ParcelaLancamento]
    rubricas: list[Rubrica]
    pagamentos: list[Pagamento]
    origens: list[Origem]
