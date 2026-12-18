"""Acesso a dados do atendimento. Todo o SQL do módulo fica aqui."""

from datetime import date

from psycopg import Connection, sql


def buscar(conn: Connection, filtros: dict, limite: int, deslocamento: int) -> tuple[list[dict], int]:
    """Pesquisa da RF00220 (no APEX: PKG_CONSULTA.CONSULTA_DEBITO)."""
    condicoes, params = [], []
    if "cadastro" in filtros:
        # Nº do cadastro geral ou a inscrição exibida (com ou sem zeros à esquerda)
        condicoes.append(sql.SQL("(a.cuni_id = %s OR ltrim(a.inscricao, '0') = ltrim(%s, '0'))"))
        params += [filtros["cadastro"], str(filtros["cadastro"])]
    if "nome" in filtros:
        condicoes.append(sql.SQL("(a.nome ILIKE %s OR a.fantasia ILIKE %s)"))
        params += [f"%{filtros['nome']}%"] * 2
    if "cpf" in filtros:
        condicoes.append(sql.SQL("a.cpf = %s"))
        params.append(filtros["cpf"])
    if "cnpj" in filtros:
        condicoes.append(sql.SQL("a.cnpj = %s"))
        params.append(filtros["cnpj"])

    # Exercício / tributo / aviso: o cadastro precisa ter um lançamento com esses dados
    lanc = []
    for campo, coluna in (("exercicio", "exercicio"), ("tributo", "titr_id"), ("aviso", "num_lancamento")):
        if campo in filtros:
            lanc.append(sql.SQL("p.{} = %s").format(sql.Identifier(coluna)))
            params.append(filtros[campo])
    if lanc:
        condicoes.append(sql.SQL("EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcelas p "
                                 "WHERE p.unif_id = a.cuni_id AND {})").format(sql.SQL(" AND ").join(lanc)))

    onde = sql.SQL(" WHERE ") + sql.SQL(" AND ").join(condicoes) if condicoes else sql.SQL("")
    consulta = sql.SQL("""
        SELECT a.cuni_id, a.inscricao, a.tipo, a.nome, a.fantasia, a.tipo_pessoa, a.cpf, a.cnpj, a.situacao,
               sirf.fn_atendimento_ressalvas(a.cuni_id) AS ressalvas,
               count(*) OVER () AS total
          FROM sirf.vw_atendimento_cadastros a{onde}
         ORDER BY a.nome, a.cuni_id
         LIMIT %s OFFSET %s
    """).format(onde=onde)

    linhas = conn.execute(consulta, params + [limite, deslocamento]).fetchall()
    if linhas:
        total = linhas[0]["total"]
    else:
        total = conn.execute(sql.SQL("SELECT count(*) AS total FROM sirf.vw_atendimento_cadastros a{onde}")
                             .format(onde=onde), params).fetchone()["total"]
    for linha in linhas:
        del linha["total"]
    return linhas, total


def obter_cadastro(conn: Connection, cuni_id: int) -> dict | None:
    return conn.execute("""
        SELECT a.cuni_id, a.inscricao, a.tipo, a.nome, a.fantasia, a.tipo_pessoa, a.cpf, a.cnpj, a.situacao,
               sirf.fn_atendimento_ressalvas(a.cuni_id) AS ressalvas
          FROM sirf.vw_atendimento_cadastros a
         WHERE a.cuni_id = %s
    """, [cuni_id]).fetchone()


def debitos(conn: Connection, cuni_id: int, data_base: date) -> list[dict]:
    """Parcelas em aberto com correção, multa e juros calculados na data (porte da PKG_OPERACOES.DEBITOS)."""
    return conn.execute("SELECT * FROM sirf_financeiro.debitos(%s, %s::timestamp)", [cuni_id, data_base]).fetchall()


def tributos(conn: Connection) -> list[dict]:
    """Lista de tributos para o filtro da pesquisa (só os que têm lançamento)."""
    return conn.execute("""
        SELECT t.id, t.descricao
          FROM sirf_financeiro.rf_tipo_tributo t
         WHERE EXISTS (SELECT 1 FROM sirf_financeiro.rf_parcelas p WHERE p.titr_id = t.id)
         ORDER BY t.descricao
    """).fetchall()


# ----------------------------------------------------------------------------
# RF00115 - detalhe do lançamento
# ----------------------------------------------------------------------------
def lancamento(conn: Connection, lanc_id: int) -> dict | None:
    return conn.execute("""
        SELECT p.lanc_id, p.unif_id AS cuni_id, p.exercicio, p.titr_id, t.descricao AS tributo,
               p.num_lancamento AS aviso, min(p.dat_lancamento)::date AS dat_lancamento,
               max(p.vlr_lancamento) AS vlr_lancamento, max(p.tot_parcelas) AS tot_parcelas,
               max(p.acordo_numero) AS acordo_numero
          FROM sirf_financeiro.rf_parcelas p
          JOIN sirf_financeiro.rf_tipo_tributo t ON t.id = p.titr_id
         WHERE p.lanc_id = %s
         GROUP BY p.lanc_id, p.unif_id, p.exercicio, p.titr_id, t.descricao, p.num_lancamento
    """, [lanc_id]).fetchone()


def parcelas_do_lancamento(conn: Connection, lanc_id: int) -> list[dict]:
    """Região "Parcela" da RF00115: todas as parcelas, de qualquer situação."""
    return conn.execute("""
        SELECT p.id, p.num_parcela, p.sta_cota_unica, p.fase, p.status, s.descricao AS situacao,
               p.dat_vencimento::date AS dat_vencimento, p.vlr_parcela_original, p.vlr_parcela,
               p.vlr_pagamento, p.data_pagto::date AS data_pagto, p.bdam_numero,
               p.cda_numero, p.cda_ano, p.jud_tj_numero, p.prot_numero,
               p.identificacao_bancaria::text AS nosso_numero, p.acordo_lanc_id,
               (SELECT max(a.acordo_numero) FROM sirf_financeiro.rf_parcelas a
                 WHERE a.lanc_id = p.acordo_lanc_id) AS acordo_destino
          FROM sirf_financeiro.rf_parcelas p
          JOIN sirf_financeiro.rf_parcela_status s ON s.id = p.past_id
         WHERE p.lanc_id = %s
         ORDER BY p.sta_cota_unica, p.num_parcela
    """, [lanc_id]).fetchall()


def rubricas_do_lancamento(conn: Connection, lanc_id: int) -> list[dict]:
    """Região "Rubrica" da RF00115: composição do lançamento (sem as cotas únicas)."""
    return conn.execute("""
        SELECT r.id AS codigo, r.descricao, sum(c.valor_original) AS valor
          FROM sirf_financeiro.rf_parcela_composicao c
          JOIN sirf_financeiro.rf_rubricas r ON r.id = c.rubr_id
          JOIN sirf_financeiro.rf_parcelas p ON p.id = c.parc_id
         WHERE p.lanc_id = %s AND p.sta_cota_unica = 'N'
         GROUP BY r.id, r.descricao
         ORDER BY r.id
    """, [lanc_id]).fetchall()


def origens_do_acordo(conn: Connection, lanc_id: int) -> list[dict]:
    """Região "Origens Parcelamento/Agregação" da RF00115: o que entrou neste acordo."""
    return conn.execute("""
        SELECT a.inscricao, o.exercicio, t.descricao AS tributo, o.num_lancamento AS aviso,
               o.num_parcela, o.vlr_parcela, o.lanc_id
          FROM sirf_financeiro.rf_parcelas o
          JOIN sirf_financeiro.rf_tipo_tributo t ON t.id = o.titr_id
          LEFT JOIN sirf.vw_atendimento_cadastros a ON a.cuni_id = o.unif_id
         WHERE o.acordo_lanc_id = %s
         ORDER BY a.inscricao, o.exercicio, t.descricao, o.num_lancamento, o.num_parcela
    """, [lanc_id]).fetchall()
