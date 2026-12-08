"""Contrato da API de atividades com a tela."""

from datetime import datetime
from decimal import Decimal

from pydantic import BaseModel, ConfigDict, Field


class AtividadeEntrada(BaseModel):
    """Campos da página RF00161."""
    model_config = ConfigDict(extra="forbid")

    ativ_cod_atividade: str | None = Field(None, max_length=12)   # vazio na inclusão = o sistema gera
    ativ_des_atividade: str | None = Field(None, max_length=500)
    grat_id: int | None = None
    cod_servico: str | None = Field(None, max_length=20)
    ativ_perm_fora_munic: str | None = Field(None, max_length=1)
    cara_aliquota: Decimal | None = Field(None, max_digits=7, decimal_places=4)
    cara_valor: Decimal | None = Field(None, max_digits=15, decimal_places=2)
    cara_sta_classificacao: str | None = Field(None, max_length=100)
    cara_sta_incidencia: str | None = Field(None, max_length=100)
    taxa_transporte: Decimal | None = Field(None, max_digits=15, decimal_places=2)


class Atividade(BaseModel):
    id: int
    ativ_cod_atividade: str
    ativ_des_atividade: str
    ativ_num_cnae: str | None = None
    grat_id: int | None = None
    grup_des_grupo: str | None = None
    svtb_id: int | None = None
    cod_servico: str | None = None
    des_servico: str | None = None
    ativ_perm_fora_munic: str
    cara_aliquota: Decimal | None = None
    cara_valor: Decimal | None = None
    cara_sta_classificacao: str | None = None
    cara_sta_incidencia: str | None = None
    taxa_transporte: Decimal | None = None
    incluido_por: str
    incluido_em: datetime
    alterado_por: str | None = None
    alterado_em: datetime | None = None


class AtividadeLinha(BaseModel):
    """Uma linha do relatório da página RF00160."""
    id: int
    ativ_cod_atividade: str
    ativ_des_atividade: str
    ativ_num_cnae: str | None = None
    grup_des_grupo: str | None = None
    cod_servico: str | None = None
    ativ_perm_fora_munic: str
    cara_aliquota: Decimal | None = None
    cara_valor: Decimal | None = None


class PaginaAtividades(BaseModel):
    itens: list[AtividadeLinha]
    total: int
    pagina: int
    tamanho: int
    paginas: int


class Opcao(BaseModel):
    valor: str
    descricao: str


class Grupo(BaseModel):
    id: int
    descricao: str


class Servico(BaseModel):
    id: int
    codigo: str
    descricao: str | None = None


class ApoioAtividades(BaseModel):
    grupos: list[Grupo]
    servicos: list[Servico]
    classificacoes: list[Opcao]
    incidencias: list[Opcao]
