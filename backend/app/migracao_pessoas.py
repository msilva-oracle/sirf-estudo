"""Migração da RF_PESSOAS do Oracle para o PostgreSQL.

Uso (dentro da pasta backend, com o .venv ativado e a VPN ligada):

  python -m app.migracao_pessoas --simular          lê e valida tudo, NÃO grava nada
  python -m app.migracao_pessoas --limpar           apaga as pessoas do PostgreSQL e migra
  python -m app.migracao_pessoas --limpar --limite 500   migra só as primeiras 500 (teste)

Configuração no backend/.env:
  ORACLE_DSN=servidor:1521/nome_do_servico
  ORACLE_USUARIO=...
  ORACLE_SENHA=...
  ORACLE_SCHEMA=SIRF_CIDADE

Regras da migração (decisões de arquitetura):
  * No Oracle o script só faz SELECT. Nada é alterado lá.
  * Nenhuma pessoa fica de fora: imóveis e empresas vão apontar para estes códigos.
    Um dado que não passa nas regras novas (CPF inválido, CNPJ duplicado, e-mail
    inválido...) é deixado em branco e o valor original vai para
    sirf.rf_pessoas_pendencias, com o motivo, para alguém corrigir depois.
  * O código (ID) do Oracle é mantido.
  * Datas e usuários de inclusão/alteração do Oracle são mantidos: as triggers de
    auditoria ficam desligadas durante a carga.
  * Tudo acontece numa transação só: se der qualquer erro, nada é gravado.
"""

import argparse
import os
import re
import sys
import time
from collections import Counter
from datetime import date, datetime
from decimal import Decimal, InvalidOperation

from . import config, documentos
from .regras import UFS

USUARIO_MIGRACAO = "MIGRACAO_ORACLE"

# Colunas da sirf.rf_pessoas, na ordem da carga
COLUNAS = (
    "id", "pess_nom_pessoa", "pess_num_cpf", "pess_num_cgc", "pess_num_rg", "pess_nom_orgao",
    "pess_nom_uf", "pess_nom_fantasia", "pess_nom_apelido", "pess_tip_pessoa", "pess_des_observacao",
    "pess_tip_cartorio", "pess_tip_contribuinte", "pess_nacionalidade", "pess_cutis",
    "cara_pagina_web", "cara_data_nascimento", "cara_categoria_prof", "cara_pis_pasep",
    "cara_titulo_eleitoral", "cara_profissao", "cara_banco", "cara_sta_banco",
    "cara_sta_enderecoinvalido", "cara_sta_profissional", "cara_estado_civil",
    "cara_nome_pai", "cara_cpf_pai", "cara_rg_pai", "cara_nome_mae", "cara_cpf_mae", "cara_rg_mae",
    "cara_sexo", "cara_sta_estrangeiro", "cara_cidade_estrangeira", "cara_pais_estrangeiro",
    "cara_doc_estrangeiro", "cara_naturalidade", "cara_escolaridade", "cara_data_obito",
    "cara_num_cnh", "cara_num_ctps", "cara_num_orgao_classe", "cara_nom_orgao_classe",
    "cara_inscr_estadual", "cara_inscr_municipal", "cara_capit_social", "cara_porte_empresa",
    "polo_passivo_exec", "cara_cod_anterior", "cara_qtd_imoveis", "cara_qtd_empresas",
    "cara_nu_ord_classe", "cara_tel_celular", "cara_tel_residencial", "cara_tel_comercial",
    "cara_tel_contato", "cara_email", "cara_orgao_competente", "cara_nr_orgao", "cara_dat_orgao",
    "sta_ativo", "sta_servidor", "cara_nom_usuario_inclusao", "cara_dat_inclusao",
    "cara_nom_usuario_alteracao", "cara_dat_alteracao",
)

# Tamanho máximo dos textos no PostgreSQL (01_rf_pessoas.sql)
_TAMANHOS = {
    "pess_nom_pessoa": 250, "pess_num_rg": 20, "pess_nom_orgao": 30, "pess_nom_fantasia": 100,
    "pess_nom_apelido": 100, "pess_des_observacao": 255, "pess_nacionalidade": 100, "pess_cutis": 100,
    "cara_pagina_web": 100, "cara_categoria_prof": 100, "cara_pis_pasep": 100,
    "cara_titulo_eleitoral": 100, "cara_profissao": 100, "cara_banco": 100, "cara_estado_civil": 100,
    "cara_nome_pai": 100, "cara_rg_pai": 100, "cara_nome_mae": 100, "cara_rg_mae": 100,
    "cara_sexo": 100, "cara_cidade_estrangeira": 100, "cara_pais_estrangeiro": 100,
    "cara_doc_estrangeiro": 100, "cara_naturalidade": 100, "cara_escolaridade": 50,
    "cara_num_cnh": 50, "cara_num_ctps": 50, "cara_num_orgao_classe": 50, "cara_nom_orgao_classe": 50,
    "cara_inscr_estadual": 30, "cara_inscr_municipal": 30, "cara_porte_empresa": 30,
    "cara_orgao_competente": 100, "cara_nr_orgao": 100,
    "cara_nom_usuario_inclusao": 100, "cara_nom_usuario_alteracao": 100,
}
_FLAGS = ("cara_sta_banco", "cara_sta_enderecoinvalido", "cara_sta_profissional",
          "cara_sta_estrangeiro", "polo_passivo_exec")
_DATAS = ("cara_data_nascimento", "cara_data_obito", "cara_dat_orgao")
_INTEIROS = ("pess_tip_cartorio", "pess_tip_contribuinte", "cara_cod_anterior",
             "cara_qtd_imoveis", "cara_qtd_empresas", "cara_nu_ord_classe")
_TELEFONES = ("cara_tel_celular", "cara_tel_residencial", "cara_tel_comercial", "cara_tel_contato")
_MAIOR_INTEIRO = 2_147_483_647


# Para cada coluna do SELECT: as colunas do Oracle de onde ela pode vir, em ordem de
# preferência (as duplicadas são juntadas com COALESCE, ADR-003). "{c}" é a coluna.
# As colunas que não existem na base conectada são ignoradas: as bases dos clientes
# nem sempre têm a mesma versão da RF_PESSOAS.
_ORIGENS = (
    ("ID", ["ID"]),
    ("PESS_NOM_PESSOA", ["PESS_NOM_PESSOA"]),
    ("PESS_NUM_CPF", [("PESS_NUM_CPF", "TO_CHAR({c})")]),
    ("PESS_NUM_CGC", [("PESS_NUM_CGC", "TRIM(TO_CHAR({c}))"),
                      ("PESS_NUM_CGC_NEW", "TRIM(TO_CHAR({c}))"),
                      ("PESS_NUM_CGC_OLD", "TRIM(TO_CHAR({c}))")]),
    ("PESS_NUM_RG", ["PESS_NUM_RG"]),
    ("PESS_NOM_ORGAO", ["PESS_NOM_ORGAO", "CARA_DES_SSP"]),
    ("PESS_NOM_UF", ["PESS_NOM_UF"]),
    ("PESS_NOM_FANTASIA", ["PESS_NOM_FANTASIA"]),
    ("PESS_NOM_APELIDO", ["PESS_NOM_APELIDO"]),
    ("PESS_TIP_PESSOA", ["PESS_TIP_PESSOA"]),
    ("PESS_DES_OBSERVACAO", ["PESS_DES_OBSERVACAO"]),
    ("PESS_TIP_CARTORIO", ["PESS_TIP_CARTORIO"]),
    ("PESS_TIP_CONTRIBUINTE", ["PESS_TIP_CONTRIBUINTE"]),
    ("PESS_NACIONALIDADE", ["PESS_NACIONALIDADE", "CARA_PAIS"]),
    ("PESS_CUTIS", ["PESS_CUTIS"]),
    ("CARA_PAGINA_WEB", ["CARA_PAGINA_WEB"]),
    ("CARA_DATA_NASCIMENTO", ["CARA_DATA_NASCIMENTO", "PESS_DAT_NASCIMENTO"]),
    ("CARA_CATEGORIA_PROF", ["CARA_CATEGORIA_PROF"]),
    ("CARA_PIS_PASEP", ["CARA_PIS_PASEP"]),
    ("CARA_TITULO_ELEITORAL", ["CARA_TITULO_ELEITORAL"]),
    ("CARA_PROFISSAO", ["CARA_PROFISSAO", "PESS_PROFISSAO"]),
    ("CARA_BANCO", ["CARA_BANCO"]),
    ("CARA_STA_BANCO", ["CARA_STA_BANCO"]),
    ("CARA_STA_ENDERECOINVALIDO", ["CARA_STA_ENDERECOINVALIDO"]),
    ("CARA_STA_PROFISSIONAL", ["CARA_STA_PROFISSIONAL"]),
    ("CARA_ESTADO_CIVIL", ["CARA_ESTADO_CIVIL", "PESS_ESTADO_CIVIL"]),
    ("CARA_NOME_PAI", ["CARA_NOME_PAI"]),
    ("CARA_CPF_PAI", [("CARA_CPF_PAI", "TO_CHAR({c})")]),
    ("CARA_RG_PAI", ["CARA_RG_PAI"]),
    ("CARA_NOME_MAE", ["CARA_NOME_MAE"]),
    ("CARA_CPF_MAE", [("CARA_CPF_MAE", "TO_CHAR({c})")]),
    ("CARA_RG_MAE", ["CARA_RG_MAE"]),
    ("CARA_SEXO", ["CARA_SEXO"]),
    ("CARA_STA_ESTRANGEIRO", ["CARA_STA_ESTRANGEIRO"]),
    ("CARA_CIDADE_ESTRANGEIRA", ["CARA_CIDADE_ESTRANGEIRA"]),
    ("CARA_PAIS_ESTRANGEIRO", ["CARA_PAIS_ESTRANGEIRO"]),
    ("CARA_DOC_ESTRANGEIRO", ["CARA_DOC_ESTRANGEIRO"]),
    ("CARA_NATURALIDADE", ["CARA_NATURALIDADE", "PESS_NATURALIDADE"]),
    ("CARA_ESCOLARIDADE", ["CARA_ESCOLARIDADE"]),
    ("CARA_DATA_OBITO", ["CARA_DATA_OBITO"]),
    ("CARA_NUM_CNH", ["CARA_NUM_CNH"]),
    ("CARA_NUM_CTPS", ["CARA_NUM_CTPS"]),
    ("CARA_NUM_ORGAO_CLASSE", ["CARA_NUM_ORGAO_CLASSE"]),
    ("CARA_NOM_ORGAO_CLASSE", ["CARA_NOM_ORGAO_CLASSE"]),
    ("CARA_INSCR_ESTADUAL", ["CARA_INSCR_ESTADUAL"]),
    ("CARA_INSCR_MUNICIPAL", ["CARA_INSCR_MUNICIPAL"]),
    ("CARA_CAPIT_SOCIAL", ["CARA_CAPIT_SOCIAL"]),
    ("CARA_PORTE_EMPRESA", ["CARA_PORTE_EMPRESA"]),
    ("POLO_PASSIVO_EXEC", ["POLO_PASSIVO_EXEC"]),
    ("CARA_COD_ANTERIOR", ["CARA_COD_ANTERIOR"]),
    ("CARA_QTD_IMOVEIS", ["CARA_QTD_IMOVEIS"]),
    ("CARA_QTD_EMPRESAS", ["CARA_QTD_EMPRESAS"]),
    ("CARA_NU_ORD_CLASSE", ["CARA_NU_ORD_CLASSE"]),
    ("CARA_TEL_CELULAR", ["CARA_TEL_CELULAR", "PESS_TELEFONE_CELULAR"]),
    ("CARA_TEL_RESIDENCIAL", ["CARA_TEL_RESIDENCIAL", "PESS_TELEFONE_RESIDENCIAL"]),
    ("CARA_TEL_COMERCIAL", ["CARA_TEL_COMERCIAL", "PESS_TELEFONE_COMERCIAL"]),
    ("CARA_TEL_CONTATO", ["CARA_TEL_CONTATO"]),
    ("CARA_EMAIL", ["CARA_EMAIL", "PESS_EMAIL"]),
    ("CARA_ORGAO_COMPETENTE", ["CARA_ORGAO_COMPETENTE"]),
    ("CARA_NR_ORGAO", ["CARA_NR_ORGAO"]),
    ("CARA_DAT_ORGAO", ["CARA_DAT_ORGAO"]),
    ("STA_ATIVO", ["STA_ATIVO",
                   ("CARA_STA_DESATIVADO", "CASE WHEN {c} = 'S' THEN 'N' WHEN {c} IS NOT NULL THEN 'S' END")]),
    ("STA_SERVIDOR", ["STA_SERVIDOR"]),
    ("CARA_NOM_USUARIO_INCLUSAO", ["CARA_NOM_USUARIO_INCLUSAO"]),
    ("CARA_DAT_INCLUSAO", ["CARA_DAT_INCLUSAO", "CARA_DATA_CADASTRO"]),
    ("CARA_NOM_USUARIO_ALTERACAO", ["CARA_NOM_USUARIO_ALTERACAO"]),
    ("CARA_DAT_ALTERACAO", ["CARA_DAT_ALTERACAO"]),
)


def colunas_conhecidas() -> set[str]:
    """Todas as colunas do Oracle que o script sabe aproveitar."""
    return {o if isinstance(o, str) else o[0] for _, origens in _ORIGENS for o in origens}


def consulta_oracle(schema: str, existentes: set[str]) -> str:
    """SELECT no Oracle só com as colunas que existem na base conectada."""
    if not re.fullmatch(r"[A-Za-z0-9_$#]+", schema):
        raise ValueError("ORACLE_SCHEMA inválido")
    existentes = {c.upper() for c in existentes}
    if "ID" not in existentes:
        raise ValueError(f"A tabela {schema}.RF_PESSOAS não foi encontrada ou não tem a coluna ID.")
    campos = []
    for apelido, origens in _ORIGENS:
        partes = []
        for origem in origens:
            coluna, modelo = (origem, "{c}") if isinstance(origem, str) else origem
            if coluna in existentes:
                partes.append(modelo.format(c=coluna))
        if not partes:
            expressao = "NULL"
        elif len(partes) == 1:
            expressao = partes[0]
        else:
            expressao = f"COALESCE({', '.join(partes)})"
        campos.append(f"{expressao} {apelido}")
    separador = ",\n       "
    return f"SELECT {separador.join(campos)}\n  FROM {schema}.RF_PESSOAS\n ORDER BY ID"


# ----------------------------------------------------------------------------
# Transformação de uma linha (função pura, testada em tests/test_migracao.py)
# ----------------------------------------------------------------------------
class Documentos:
    """Guarda CPFs e CNPJs já usados, para achar duplicados durante a carga."""

    def __init__(self):
        self.cpf: dict[str, int] = {}
        self.cnpj: dict[str, int] = {}


def _texto(valor):
    if valor is None:
        return None
    if isinstance(valor, str):
        valor = valor.strip()
        return valor or None
    return valor


def transformar(linha: dict, vistos: Documentos) -> tuple[dict, list[tuple[str, str, str]]]:
    """Converte uma linha do Oracle. Devolve (dados, pendências [(campo, valor_original, motivo)])."""
    d = {coluna: _texto(linha.get(coluna.upper(), linha.get(coluna))) for coluna in COLUNAS}
    pend: list[tuple[str, str, str]] = []

    def descartar(campo, motivo):
        pend.append((campo, str(d[campo]), motivo))
        d[campo] = None

    if not d["pess_nom_pessoa"]:
        d["pess_nom_pessoa"] = "(SEM NOME NO SISTEMA ANTIGO)"
        pend.append(("pess_nom_pessoa", "", "Pessoa sem nome no Oracle"))

    # CPF era NUMBER no Oracle: devolve os zeros à esquerda
    cpf = documentos.normaliza(d["pess_num_cpf"])
    if cpf and cpf.isdigit():
        cpf = None if int(cpf) == 0 else (cpf.zfill(11) if len(cpf) <= 11 else cpf)
    d["pess_num_cpf"] = cpf

    cnpj = documentos.normaliza(d["pess_num_cgc"])
    if cnpj and cnpj.isdigit():
        cnpj = None if int(cnpj) == 0 else cnpj.zfill(14)
    d["pess_num_cgc"] = cnpj

    # Tipo de pessoa: se vier vazio ou estranho, deduz pelo documento
    tipo = (d["pess_tip_pessoa"] or "").upper()
    if tipo not in ("F", "J"):
        deduzido = "J" if d["pess_num_cgc"] and not d["pess_num_cpf"] else "F"
        pend.append(("pess_tip_pessoa", str(d["pess_tip_pessoa"]), f"Tipo de pessoa inválido; assumido {deduzido}"))
        tipo = deduzido
    d["pess_tip_pessoa"] = tipo

    # Física não tem CNPJ, jurídica não tem CPF
    if tipo == "F" and d["pess_num_cgc"]:
        descartar("pess_num_cgc", "Pessoa física com CNPJ")
    if tipo == "J" and d["pess_num_cpf"]:
        descartar("pess_num_cpf", "Pessoa jurídica com CPF")

    if d["pess_num_cpf"]:
        if not documentos.cpf_valido(d["pess_num_cpf"]):
            descartar("pess_num_cpf", "CPF com dígito verificador inválido")
        elif d["pess_num_cpf"] in vistos.cpf:
            descartar("pess_num_cpf", f"CPF duplicado (já está na pessoa {vistos.cpf[d['pess_num_cpf']]})")
        else:
            vistos.cpf[d["pess_num_cpf"]] = d["id"]
    if d["pess_num_cgc"]:
        if not documentos.cnpj_valido(d["pess_num_cgc"]):
            descartar("pess_num_cgc", "CNPJ com dígito verificador inválido")
        elif d["pess_num_cgc"] in vistos.cnpj:
            descartar("pess_num_cgc", f"CNPJ duplicado (já está na pessoa {vistos.cnpj[d['pess_num_cgc']]})")
        else:
            vistos.cnpj[d["pess_num_cgc"]] = d["id"]

    if tipo == "F" and not d["pess_num_cpf"] and not any(p[0] == "pess_num_cpf" for p in pend):
        pend.append(("pess_num_cpf", "", "Pessoa física sem CPF"))
    if tipo == "J" and not d["pess_num_cgc"] and not any(p[0] == "pess_num_cgc" for p in pend):
        pend.append(("pess_num_cgc", "", "Pessoa jurídica sem CNPJ"))

    for campo in ("cara_cpf_pai", "cara_cpf_mae"):
        valor = documentos.normaliza(d[campo])
        d[campo] = valor.zfill(11) if valor and valor.isdigit() and len(valor) <= 11 else valor
        if d[campo] and not documentos.cpf_valido(d[campo]):
            descartar(campo, "CPF inválido")

    # Flags S/N
    ativo = (d["sta_ativo"] or "S").upper()[:1]
    d["sta_ativo"] = ativo if ativo in ("S", "N") else "S"
    servidor = (d["sta_servidor"] or "").upper()[:1]
    if d["sta_servidor"] and servidor not in ("S", "N"):
        descartar("sta_servidor", "Servidor público diferente de S/N")
    else:
        d["sta_servidor"] = servidor or None
    for campo in _FLAGS:
        if d[campo]:
            d[campo] = str(d[campo]).upper()[:1]

    if d["pess_nom_uf"]:
        d["pess_nom_uf"] = d["pess_nom_uf"].upper()
        if d["pess_nom_uf"] not in UFS:
            descartar("pess_nom_uf", "UF inexistente")

    for campo in _TELEFONES:
        if d[campo]:
            digitos = re.sub(r"\D", "", str(d[campo]))
            if not digitos or len(digitos) > 20:
                descartar(campo, "Telefone sem números ou longo demais")
            else:
                d[campo] = digitos

    if d["cara_email"]:
        d["cara_email"] = d["cara_email"].lower()
        if len(d["cara_email"]) > 254 or not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", d["cara_email"]):
            descartar("cara_email", "E-mail inválido")

    for campo in _DATAS:
        if isinstance(d[campo], datetime):
            d[campo] = d[campo].date()

    for campo in _INTEIROS:
        valor = d[campo]
        if valor is None:
            continue
        try:
            numero = int(Decimal(str(valor).strip()))
            if abs(numero) > _MAIOR_INTEIRO and campo != "cara_cod_anterior":
                raise ValueError
            d[campo] = numero
        except (InvalidOperation, ValueError):
            descartar(campo, "Valor não numérico")

    if d["cara_capit_social"] is not None:
        try:
            valor = Decimal(str(d["cara_capit_social"])).quantize(Decimal("0.01"))
            if abs(valor) >= Decimal("1e13"):
                raise InvalidOperation
            d["cara_capit_social"] = valor
        except InvalidOperation:
            descartar("cara_capit_social", "Capital social fora do limite")

    for campo, limite in _TAMANHOS.items():
        if isinstance(d[campo], str) and len(d[campo]) > limite:
            pend.append((campo, d[campo], f"Texto cortado em {limite} caracteres"))
            d[campo] = d[campo][:limite]

    d["cara_nom_usuario_inclusao"] = d["cara_nom_usuario_inclusao"] or USUARIO_MIGRACAO
    d["cara_dat_inclusao"] = d["cara_dat_inclusao"] or datetime.now()

    return d, pend


# ----------------------------------------------------------------------------
# Execução
# ----------------------------------------------------------------------------
_DDL_PENDENCIAS = """
CREATE TABLE IF NOT EXISTS sirf.rf_pessoas_pendencias (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  pess_id         bigint       NOT NULL,
  campo           varchar(60)  NOT NULL,
  valor_original  text,
  motivo          varchar(200) NOT NULL,
  sta_resolvida   char(1)      NOT NULL DEFAULT 'N',
  data_hora       timestamptz  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_rf_pessoas_pendencias_pessoa ON sirf.rf_pessoas_pendencias (pess_id);
"""


def _config_oracle() -> dict:
    faltando = [c for c in ("ORACLE_DSN", "ORACLE_USUARIO", "ORACLE_SENHA") if not os.environ.get(c)]
    if faltando:
        sys.exit(f"Faltam no backend/.env: {', '.join(faltando)}. Veja o .env.example.")
    return {
        "dsn": os.environ["ORACLE_DSN"],
        "user": os.environ["ORACLE_USUARIO"],
        "password": os.environ["ORACLE_SENHA"],
        "schema": os.environ.get("ORACLE_SCHEMA", "SIRF_CIDADE"),
    }


def main(args: list[str]) -> int:
    opcoes = argparse.ArgumentParser(description="Migra a RF_PESSOAS do Oracle para o PostgreSQL.")
    opcoes.add_argument("--simular", action="store_true", help="só lê e valida; não grava nada")
    opcoes.add_argument("--limpar", action="store_true", help="apaga as pessoas do PostgreSQL antes de migrar")
    opcoes.add_argument("--limite", type=int, help="migra só as N primeiras pessoas (para testar)")
    opcoes = opcoes.parse_args(args)

    import oracledb
    import psycopg

    ora = _config_oracle()
    inicio = time.time()

    print(f"Conectando no Oracle ({ora['dsn']})...")
    with oracledb.connect(user=ora["user"], password=ora["password"], dsn=ora["dsn"]) as conn_ora:
        cur = conn_ora.cursor()
        cur.arraysize = 5000
        cur.execute("SELECT column_name FROM all_tab_columns "
                    "WHERE owner = UPPER(:dono) AND table_name = 'RF_PESSOAS'", dono=ora["schema"])
        existentes = {linha[0] for linha in cur}
        if not existentes:
            print(f"Não achei a tabela {ora['schema'].upper()}.RF_PESSOAS com este usuário.")
            print("Confira o ORACLE_SCHEMA no .env (é o dono da tabela).")
            return 1
        ignoradas = sorted(colunas_conhecidas() - existentes)
        novas = sorted(existentes - colunas_conhecidas())
        if ignoradas:
            print(f"Colunas que não existem nesta base (ficam em branco): {', '.join(ignoradas)}")
        if novas:
            print(f"Colunas desta base que o script não migra: {', '.join(novas)}")
        cur.execute(consulta_oracle(ora["schema"], existentes))
        nomes = [c[0] for c in cur.description]

        vistos = Documentos()
        linhas, pendencias = [], []
        for registro in cur:
            dados, pend = transformar(dict(zip(nomes, registro)), vistos)
            linhas.append(tuple(dados[c] for c in COLUNAS))
            pendencias += [(dados["id"], *p) for p in pend]
            if len(linhas) % 20000 == 0:
                print(f"  {len(linhas):,} lidas...".replace(",", "."))
            if opcoes.limite and len(linhas) >= opcoes.limite:
                break

    print(f"Lidas {len(linhas):,} pessoas do Oracle.".replace(",", "."))

    if not opcoes.simular:
        with psycopg.connect(config.DATABASE_URL) as conn_pg:
            existentes = conn_pg.execute("SELECT count(*) FROM sirf.rf_pessoas").fetchone()[0]
            if existentes and not opcoes.limpar:
                print(f"\nA sirf.rf_pessoas já tem {existentes} pessoas (os dados de teste, por exemplo).")
                print("Rode de novo com --limpar para apagá-las antes da migração.")
                return 1

            conn_pg.execute(_DDL_PENDENCIAS)
            if opcoes.limpar:
                conn_pg.execute("TRUNCATE sirf.rf_pessoas, sirf.rf_pessoas_historico, "
                                "sirf.rf_pessoas_pendencias RESTART IDENTITY")
            # Mantém as datas e usuários originais: triggers de auditoria desligadas só nesta transação
            conn_pg.execute("ALTER TABLE sirf.rf_pessoas DISABLE TRIGGER USER")

            print("Gravando no PostgreSQL...")
            with conn_pg.cursor().copy(
                    f"COPY sirf.rf_pessoas ({', '.join(COLUNAS)}) FROM STDIN") as copia:
                for linha in linhas:
                    copia.write_row(linha)
            with conn_pg.cursor().copy(
                    "COPY sirf.rf_pessoas_pendencias (pess_id, campo, valor_original, motivo) FROM STDIN") as copia:
                for pend in pendencias:
                    copia.write_row(pend)

            conn_pg.execute("ALTER TABLE sirf.rf_pessoas ENABLE TRIGGER USER")
            # O próximo cadastro feito pela tela continua depois do maior código do Oracle
            conn_pg.execute("SELECT setval(pg_get_serial_sequence('sirf.rf_pessoas', 'id'), "
                            "(SELECT coalesce(max(id), 1) FROM sirf.rf_pessoas))")
        # Saiu do "with" sem erro = COMMIT. Qualquer erro antes disso = ROLLBACK de tudo.

    print("\n" + ("SIMULAÇÃO: nada foi gravado." if opcoes.simular else "Migração concluída."))
    print(f"Pessoas: {len(linhas):,}".replace(",", "."))
    pessoas_com_pendencia = len({p[0] for p in pendencias})
    print(f"Pessoas com alguma pendência: {pessoas_com_pendencia:,}".replace(",", "."))
    if pendencias:
        print("\nPendências por motivo:")
        motivos = Counter(re.sub(r"\(já está na pessoa \d+\)", "", p[3]).strip() for p in pendencias)
        for motivo, qtd in motivos.most_common():
            print(f"  {qtd:>8,}  {motivo}".replace(",", "."))
    print(f"\nTempo: {time.time() - inicio:.1f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
