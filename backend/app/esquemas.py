"""Formato dos dados que entram e saem da API (o contrato com a tela).

Aqui só se confere tipo e tamanho. Regra de negócio fica em regras.py.
"""

from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field


class Login(BaseModel):
    login: str = Field(..., min_length=1, max_length=50)
    senha: str = Field(..., min_length=1, max_length=200)


class Usuario(BaseModel):
    login: str
    nome: str


class Sessao(BaseModel):
    token: str
    usuario: Usuario


class PessoaEntrada(BaseModel):
    """Campos da página RF00017."""
    model_config = ConfigDict(extra="forbid")

    pess_tip_pessoa: str | None = Field(None, max_length=1)
    pess_nom_pessoa: str | None = Field(None, max_length=250)
    pess_nom_fantasia: str | None = Field(None, max_length=100)
    pess_num_cpf: str | None = Field(None, max_length=20)
    pess_num_cgc: str | None = Field(None, max_length=20)
    pess_num_rg: str | None = Field(None, max_length=20)
    pess_nom_orgao: str | None = Field(None, max_length=30)
    pess_nom_uf: str | None = Field(None, max_length=2)
    sta_servidor: str | None = Field(None, max_length=1)
    cara_cod_anterior: int | None = None
    cara_qtd_imoveis: int | None = None
    cara_qtd_empresas: int | None = None
    cara_nu_ord_classe: int | None = None
    cara_tel_celular: str | None = Field(None, max_length=20)
    cara_tel_residencial: str | None = Field(None, max_length=20)
    cara_tel_comercial: str | None = Field(None, max_length=20)
    cara_tel_contato: str | None = Field(None, max_length=20)
    cara_email: str | None = Field(None, max_length=254)
    cara_orgao_competente: str | None = Field(None, max_length=100)
    cara_nr_orgao: str | None = Field(None, max_length=100)
    cara_dat_orgao: date | None = None


class Pessoa(PessoaEntrada):
    model_config = ConfigDict(extra="ignore")

    id: int
    sta_ativo: str
    cara_nom_usuario_inclusao: str
    cara_dat_inclusao: datetime
    cara_nom_usuario_alteracao: str | None = None
    cara_dat_alteracao: datetime | None = None


class PessoaLinha(BaseModel):
    """Uma linha da "Relação de Pessoas" (página RF00016)."""
    id: int
    pess_nom_pessoa: str
    pess_nom_fantasia: str | None = None
    pess_num_cpf: str | None = None
    pess_num_cgc: str | None = None
    pess_num_rg: str | None = None
    pess_nom_orgao: str | None = None
    pess_nom_uf: str | None = None
    pess_tip_pessoa: str
    sta_ativo: str
    sta_servidor: str | None = None


class PaginaPessoas(BaseModel):
    itens: list[PessoaLinha]
    total: int
    pagina: int
    tamanho: int
    paginas: int


class RegistroHistorico(BaseModel):
    id: int
    operacao: str
    alteracoes: dict
    usuario: str
    data_hora: datetime


# ----------------------------------------------------------------------------
# Assistente de IA
# ----------------------------------------------------------------------------
class MensagemChat(BaseModel):
    papel: Literal["usuario", "assistente"]
    texto: str = Field(max_length=4000)


class PerguntaChat(BaseModel):
    pergunta: str = Field(min_length=1, max_length=1000)
    historico: list[MensagemChat] = Field(default_factory=list, max_length=20)


class RespostaChat(BaseModel):
    resposta: str
    modelo: str | None = None   # "provedor:modelo" que respondeu (ex.: openrouter:deepseek/deepseek-chat)
