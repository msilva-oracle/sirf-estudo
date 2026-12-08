"""Acesso a dados das atividades. Todo o SQL do cadastro de atividades fica aqui."""

from psycopg import Connection, sql

# Colunas que a ficha (RF00161) grava
CAMPOS_GRAVAVEIS = (
    "ativ_cod_atividade", "ativ_des_atividade", "grat_id", "svtb_id", "ativ_perm_fora_munic",
    "cara_aliquota", "cara_valor", "cara_sta_classificacao", "cara_sta_incidencia", "taxa_transporte",
)

_FICHA = """
    SELECT a.id, a.ativ_cod_atividade, a.ativ_des_atividade, a.ativ_num_cnae,
           a.grat_id, g.grup_des_grupo,
           a.svtb_id, s.svtb_des_servico AS cod_servico, s.descricao AS des_servico,
           a.ativ_perm_fora_munic, a.cara_aliquota, a.cara_valor,
           a.cara_sta_classificacao, a.cara_sta_incidencia, a.taxa_transporte,
           a.incluido_por, a.incluido_em, a.alterado_por, a.alterado_em
      FROM sirf.il_atividades a
      LEFT JOIN sirf.il_grupos_atividades g ON g.id = a.grat_id
      LEFT JOIN sirf.rf_lista_servicos s    ON s.id = a.svtb_id
"""


def buscar(conn: Connection, filtros: dict, limite: int, deslocamento: int) -> tuple[list[dict], int]:
    """Relatório da página RF00160."""
    condicoes, params = [], []
    if "codigo" in filtros:
        condicoes.append(sql.SQL("a.ativ_cod_atividade LIKE %s"))
        params.append(f"{filtros['codigo']}%")
    if "descricao" in filtros:
        condicoes.append(sql.SQL("a.ativ_des_atividade ILIKE %s"))
        params.append(f"%{filtros['descricao']}%")
    if filtros.get("tipo") == "cnae":
        condicoes.append(sql.SQL("a.ativ_num_cnae IS NOT NULL"))
    elif filtros.get("tipo") == "municipal":
        condicoes.append(sql.SQL("a.ativ_num_cnae IS NULL"))
    if "grupo" in filtros:
        condicoes.append(sql.SQL("a.grat_id = %s"))
        params.append(filtros["grupo"])

    onde = sql.SQL(" WHERE ") + sql.SQL(" AND ").join(condicoes) if condicoes else sql.SQL("")
    consulta = sql.SQL("""
        SELECT a.id, a.ativ_cod_atividade, a.ativ_des_atividade, a.ativ_num_cnae,
               g.grup_des_grupo, s.svtb_des_servico AS cod_servico,
               a.ativ_perm_fora_munic, a.cara_aliquota, a.cara_valor,
               count(*) OVER () AS total
          FROM sirf.il_atividades a
          LEFT JOIN sirf.il_grupos_atividades g ON g.id = a.grat_id
          LEFT JOIN sirf.rf_lista_servicos s    ON s.id = a.svtb_id{onde}
         ORDER BY a.ativ_cod_atividade
         LIMIT %s OFFSET %s
    """).format(onde=onde)

    linhas = conn.execute(consulta, params + [limite, deslocamento]).fetchall()
    if linhas:
        total = linhas[0]["total"]
    else:
        total = conn.execute(sql.SQL("SELECT count(*) AS total FROM sirf.il_atividades a{onde}").format(onde=onde),
                             params).fetchone()["total"]
    for linha in linhas:
        del linha["total"]
    return linhas, total


def obter(conn: Connection, atividade_id: int) -> dict | None:
    return conn.execute(_FICHA + " WHERE a.id = %s", [atividade_id]).fetchone()


def id_pelo_codigo(conn: Connection, codigo: str, ignorar_id: int | None) -> int | None:
    linha = conn.execute(
        "SELECT id FROM sirf.il_atividades WHERE ativ_cod_atividade = %s AND id IS DISTINCT FROM %s",
        [codigo, ignorar_id]).fetchone()
    return linha["id"] if linha else None


def proximo_codigo(conn: Connection) -> str:
    """Próximo código numérico, como o MAX()+1 do APEX, mas sem repetir.

    A trava (advisory lock) vale até o fim da transação: se dois usuários incluírem
    ao mesmo tempo, o segundo espera o primeiro gravar e pega o número seguinte.
    """
    conn.execute("SELECT pg_advisory_xact_lock(hashtext('sirf.il_atividades.ativ_cod_atividade'))")
    linha = conn.execute(
        r"""SELECT coalesce(max(CASE WHEN ativ_cod_atividade ~ '^\d+$' THEN ativ_cod_atividade::bigint END), 0) + 1
                   AS proximo
              FROM sirf.il_atividades""").fetchone()
    return str(linha["proximo"])


def grupo_existe(conn: Connection, grupo_id: int) -> bool:
    return conn.execute("SELECT 1 FROM sirf.il_grupos_atividades WHERE id = %s", [grupo_id]).fetchone() is not None


def servico_pelo_codigo(conn: Connection, codigo: str) -> int | None:
    linha = conn.execute("SELECT id FROM sirf.rf_lista_servicos WHERE svtb_des_servico = %s", [codigo]).fetchone()
    return linha["id"] if linha else None


def inserir_servico(conn: Connection, codigo: str, descricao: str, aliquota) -> int:
    return conn.execute(
        """INSERT INTO sirf.rf_lista_servicos (svtb_des_servico, descricao, aliquota_issqn)
           VALUES (%s, %s, %s) RETURNING id""",
        [codigo, descricao, aliquota]).fetchone()["id"]


def inserir(conn: Connection, dados: dict) -> int:
    campos = [c for c in CAMPOS_GRAVAVEIS if c in dados]
    consulta = sql.SQL("INSERT INTO sirf.il_atividades ({}) VALUES ({}) RETURNING id").format(
        sql.SQL(", ").join(map(sql.Identifier, campos)),
        sql.SQL(", ").join(sql.Placeholder() * len(campos)))
    return conn.execute(consulta, [dados[c] for c in campos]).fetchone()["id"]


def atualizar(conn: Connection, atividade_id: int, dados: dict) -> None:
    campos = [c for c in CAMPOS_GRAVAVEIS if c in dados]
    atribuicoes = sql.SQL(", ").join(sql.SQL("{} = %s").format(sql.Identifier(c)) for c in campos)
    conn.execute(sql.SQL("UPDATE sirf.il_atividades SET {} WHERE id = %s").format(atribuicoes),
                 [dados[c] for c in campos] + [atividade_id])


def vinculos(conn: Connection, atividade_id: int) -> dict:
    """Quantos registros usam a atividade (validações de exclusão da página 161)."""
    return conn.execute(
        """SELECT (SELECT count(*) FROM sirf.il_contribuintes WHERE atit_id = %(id)s) AS principal,
                  (SELECT count(*) FROM sirf.il_contribuintes_x_atividades
                    WHERE ativ_id = %(id)s OR cnae_id = %(id)s) AS contribuintes,
                  (SELECT count(*) FROM sirf.il_sub_atividades WHERE ativ_id = %(id)s) AS subatividades""",
        {"id": atividade_id}).fetchone()


def excluir(conn: Connection, atividade_id: int) -> None:
    conn.execute("DELETE FROM sirf.il_atividades WHERE id = %s", [atividade_id])


def historico(conn: Connection, atividade_id: int, limite: int = 50) -> list[dict]:
    return conn.execute(
        """SELECT id, operacao, alteracoes, usuario, data_hora
             FROM sirf.rf_historico
            WHERE tabela = 'il_atividades' AND registro_id = %s
            ORDER BY data_hora DESC, id DESC
            LIMIT %s""",
        [atividade_id, limite]).fetchall()


# ----------------------------------------------------------------------------
# Listas da tela
# ----------------------------------------------------------------------------
def grupos(conn: Connection) -> list[dict]:
    return conn.execute(
        "SELECT id, grup_des_grupo AS descricao FROM sirf.il_grupos_atividades ORDER BY grup_des_grupo").fetchall()


def servicos(conn: Connection) -> list[dict]:
    return conn.execute(
        """SELECT id, svtb_des_servico AS codigo, descricao
             FROM sirf.rf_lista_servicos ORDER BY svtb_des_servico""").fetchall()


def dominio(conn: Connection, tabela: str, coluna: str) -> list[dict]:
    return conn.execute(
        """SELECT domi_valor AS valor, domi_des_campo AS descricao
             FROM sirf.rf_dominios
            WHERE domi_nom_tabela = %s AND domi_nom_coluna = %s
            ORDER BY domi_des_campo""",
        [tabela, coluna]).fetchall()
