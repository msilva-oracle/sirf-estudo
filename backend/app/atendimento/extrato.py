"""Extrato de débitos em PDF (no APEX: Jasper RF0022103, chamado pela RF00221).

Usa a fpdf2 (pura Python, sem dependências do sistema), com a fonte Helvetica
embutida no PDF. Essa fonte só tem os caracteres do Latin-1: o que vier fora
disso (por exemplo, descrições com acento quebrado vindas do Oracle) vira "?".
"""

from datetime import date, datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

from fpdf import FPDF

from .. import documentos

_FUSO = ZoneInfo("America/Sao_Paulo")
_COLUNAS = (  # título, largura (mm), alinhamento
    ("Exercício", 18, "C"), ("Tributo", 62, "L"), ("Aviso", 16, "C"), ("Parc.", 12, "C"),
    ("Vencimento", 22, "C"), ("Principal", 22, "R"), ("Correção", 20, "R"), ("Multa", 19, "R"),
    ("Juros", 20, "R"), ("Honorários", 21, "R"), ("Total", 25, "R"),
)
_VALORES = ("vlr_parcela", "vlr_correcao", "vlr_multa", "vlr_juros", "vlr_honorarios", "vlr_total")


def _t(texto) -> str:
    """Deixa o texto dentro do Latin-1 da fonte Helvetica."""
    return str(texto or "").encode("latin-1", "replace").decode("latin-1")


def _cabe(pdf: FPDF, texto: str, largura: float) -> str:
    """Corta o texto (com "...") para caber na coluna, sem invadir a vizinha."""
    texto = _t(texto)
    limite = largura - 2  # folga das margens internas da célula
    if pdf.get_string_width(texto) <= limite:
        return texto
    while texto and pdf.get_string_width(texto + "...") > limite:
        texto = texto[:-1]
    return texto.rstrip() + "..."


def moeda(valor) -> str:
    """1234.5 -> '1.234,50'"""
    return f"{Decimal(valor or 0):,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")


def _documento(cadastro: dict) -> str:
    valor = cadastro.get("cnpj") or cadastro.get("cpf")
    if not valor:
        return "-"
    rotulo = "CNPJ" if cadastro.get("cnpj") else "CPF"
    return f"{rotulo} {documentos.formata(valor) or valor}"


class _Pdf(FPDF):
    def __init__(self, emitido_por: str):
        super().__init__(orientation="L", unit="mm", format="A4")
        self.emitido_por = emitido_por
        self.emitido_em = datetime.now(_FUSO)
        self.set_auto_page_break(auto=True, margin=16)
        self.set_margins(12, 12, 12)

    def header(self):
        self.set_font("Helvetica", "B", 13)
        self.cell(0, 7, _t("Prefeitura Modelo - Secretaria da Fazenda"), new_x="LMARGIN", new_y="NEXT")
        self.set_font("Helvetica", "", 10)
        self.set_text_color(80, 90, 100)
        self.cell(0, 5, _t("SIRF - Atendimento ao contribuinte"), new_x="LMARGIN", new_y="NEXT")
        self.set_text_color(0, 0, 0)
        self.ln(2)

    def footer(self):
        self.set_y(-12)
        self.set_font("Helvetica", "", 8)
        self.set_text_color(110, 120, 130)
        self.cell(0, 5, _t(f"Emitido em {self.emitido_em:%d/%m/%Y %H:%M} por {self.emitido_por}. "
                           "Este extrato não é certidão e não quita débitos."), align="L")
        self.cell(0, 5, _t(f"Página {self.page_no()}/{{nb}}"), align="R")
        self.set_text_color(0, 0, 0)


def gerar(cadastro: dict, data_base: date, lancamentos: list[dict], resumo: dict, emitido_por: str,
          selecionadas: bool = False) -> bytes:
    pdf = _Pdf(emitido_por)
    pdf.alias_nb_pages()
    pdf.add_page()

    # Título e identificação
    pdf.set_font("Helvetica", "B", 15)
    titulo = "Extrato de débitos - parcelas selecionadas" if selecionadas else "Extrato de débitos"
    pdf.cell(0, 9, _t(titulo), new_x="LMARGIN", new_y="NEXT")
    pdf.set_font("Helvetica", "", 10)
    linhas = (
        ("Contribuinte", cadastro.get("nome") or "-"),
        ("Inscrição", f"{cadastro['inscricao']}  ({cadastro['tipo']}, cadastro nº {cadastro['cuni_id']})"),
        ("Documento", _documento(cadastro)),
        ("Valores calculados para", f"{data_base:%d/%m/%Y}"),
    )
    for rotulo, valor in linhas:
        pdf.set_font("Helvetica", "B", 10)
        pdf.cell(48, 6, _t(rotulo))
        pdf.set_font("Helvetica", "", 10)
        pdf.cell(0, 6, _t(valor), new_x="LMARGIN", new_y="NEXT")
    pdf.ln(3)

    if not lancamentos:
        pdf.set_font("Helvetica", "", 11)
        pdf.cell(0, 8, _t("Não há débitos em aberto nesta data."), new_x="LMARGIN", new_y="NEXT")
        return bytes(pdf.output())

    _cabecalho_tabela(pdf)
    pdf.set_font("Helvetica", "", 9)
    for lancamento in lancamentos:
        tributo = lancamento.get("tributo") or ""
        if lancamento.get("acordo_numero"):
            tributo = f"{tributo} (acordo {lancamento['acordo_numero']})"
        if lancamento.get("fase") and lancamento["fase"] != "Normal":
            tributo = f"{tributo} - {lancamento['fase']}"
        for parcela in lancamento["parcelas"]:
            if pdf.will_page_break(6):
                pdf.add_page()
                _cabecalho_tabela(pdf)
                pdf.set_font("Helvetica", "", 9)
            celulas = (str(lancamento["exercicio"]), _cabe(pdf, tributo, _COLUNAS[1][1]), str(lancamento["aviso"]),
                       str(parcela["num_parcela"]), f"{parcela['dat_vencimento']:%d/%m/%Y}",
                       *(moeda(parcela[c]) for c in _VALORES))
            for (_, largura, alinha), texto in zip(_COLUNAS, celulas):
                pdf.cell(largura, 6, _t(texto), border="B", align=alinha)
            pdf.ln()

    # Totais
    pdf.set_font("Helvetica", "B", 9)
    largura_rotulo = sum(c[1] for c in _COLUNAS[:5])
    pdf.cell(largura_rotulo, 7, _t(f"Total ({resumo['qtd_parcelas']} parcelas)"), align="R")
    totais = {c: sum((p[c] for l in lancamentos for p in l["parcelas"]), Decimal(0)) for c in _VALORES}
    for (_, largura, _), campo in zip(_COLUNAS[5:], _VALORES):
        pdf.cell(largura, 7, _t(moeda(totais[campo])), align="R")
    pdf.ln(10)

    pdf.set_font("Helvetica", "", 10)
    pdf.cell(0, 6, _t(f"Vencido: R$ {moeda(resumo['vencido'])}    A vencer: R$ {moeda(resumo['a_vencer'])}    "
                      f"Total: R$ {moeda(resumo['total'])}"), new_x="LMARGIN", new_y="NEXT")
    pdf.set_font("Helvetica", "", 8)
    pdf.set_text_color(80, 90, 100)
    pdf.multi_cell(0, 4, _t("Correção, multa e juros calculados para a data acima, conforme a legislação do "
                            "município. Depois dessa data os valores mudam: emita a guia de pagamento atualizada."))
    return bytes(pdf.output())


def _cabecalho_tabela(pdf: FPDF):
    pdf.set_font("Helvetica", "B", 9)
    pdf.set_fill_color(228, 238, 242)
    for titulo, largura, alinha in _COLUNAS:
        pdf.cell(largura, 7, _t(titulo), align=alinha, fill=True)
    pdf.ln()
