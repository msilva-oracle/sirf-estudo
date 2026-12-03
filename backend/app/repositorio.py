"""Acesso a dados (PostgreSQL). Todo o SQL do sistema fica aqui.

O resto do código não sabe qual é o banco: se a fonte mudar, troca-se
este arquivo e as regras continuam iguais.
"""

from psycopg import Connection, sql

# Campos que a página RF00017 grava (lista branca: nada fora daqui entra no SQL)
CAMPOS_EDITAVEIS = (
    "pess_tip_pessoa", "pess_nom_pessoa", "pess_nom_fantasia",
    "pess_num_cpf", "pess_num_cgc", "pess_num_rg", "pess_nom_orgao", "pess_nom_uf",
    "sta_servidor",
    "cara_cod_anterior", "cara_qtd_imoveis", "cara_qtd_empresas", "cara_nu_ord_classe",
    "cara_tel_celular", "cara_tel_residencial", "cara_tel_comercial", "cara_tel_contato",
    "cara_email", "cara_orgao_competente", "cara_nr_orgao", "cara_dat_orgao",
)

CAMPOS_LEITURA = ("id",) + CAMPOS_EDITAVEIS + (
    "sta_ativo",
    "cara_nom_usuario_inclusao", "cara_dat_inclusao",
    "cara_nom_usuario_alteracao", "cara_dat_alteracao",
)

_LEITURA = sql.SQL(", ").join(map(sql.Identifier, CAMPOS_LEITURA))


# ----------------------------------------------------------------------------
# Pessoas
# ----------------------------------------------------------------------------
def definir_usuario(conn: Connection, login: str) -> None:
    """Informa ao banco quem está operando, até o fim da transação.

    As triggers de auditoria leem este valor (equivale ao v('APP_USER') do APEX).
    """
    conn.execute("SELECT set_config('app.usuario', %s, true)", [login])


def buscar_pessoas(conn: Connection, filtros: dict, limite: int, deslocamento: int) -> tuple[list[dict], int]:
    """Consulta da região "Relação de Pessoas" (página RF00016)."""
    condicoes, params = [], []
    if "id" in filtros:
        condicoes.append(sql.SQL("id = %s"))
        params.append(filtros["id"])
    if "nome" in filtros:
        condicoes.append(sql.SQL("pess_nom_pessoa ILIKE %s"))
        params.append(f"%{filtros['nome']}%")
    if "cpf" in filtros:
        condicoes.append(sql.SQL("pess_num_cpf = %s"))
        params.append(filtros["cpf"])
    if "cnpj" in filtros:
        condicoes.append(sql.SQL("pess_num_cgc = %s"))
        params.append(filtros["cnpj"])

    onde = sql.SQL(" WHERE ") + sql.SQL(" AND ").join(condicoes) if condicoes else sql.SQL("")
    consulta = sql.SQL("""
        SELECT id, pess_nom_pessoa, pess_nom_fantasia, pess_num_cpf, pess_num_cgc,
               pess_num_rg, pess_nom_orgao, pess_nom_uf, pess_tip_pessoa,
               sta_ativo, sta_servidor,
               count(*) OVER () AS total
          FROM sirf.rf_pessoas{onde}
         ORDER BY pess_nom_pessoa, id
         LIMIT %s OFFSET %s
    """).format(onde=onde)

    linhas = conn.execute(consulta, params + [limite, deslocamento]).fetchall()
    if linhas:
        total = linhas[0]["total"]
    else:
        total = conn.execute(sql.SQL("SELECT count(*) AS total FROM sirf.rf_pessoas{onde}").format(onde=onde),
                             params).fetchone()["total"]
    for linha in linhas:
        del linha["total"]
    return linhas, total


def obter_pessoa(conn: Connection, pessoa_id: int) -> dict | None:
    return conn.execute(sql.SQL("SELECT {} FROM sirf.rf_pessoas WHERE id = %s").format(_LEITURA),
                        [pessoa_id]).fetchone()


def documento_em_uso(conn: Connection, coluna: str, valor: str, ignorar_id: int | None) -> int | None:
    """Código da pessoa que já usa este CPF/CNPJ (fora a própria), ou None."""
    if coluna not in ("pess_num_cpf", "pess_num_cgc"):
        raise ValueError(coluna)
    consulta = sql.SQL("SELECT id FROM sirf.rf_pessoas WHERE {} = %s AND id IS DISTINCT FROM %s LIMIT 1").format(
        sql.Identifier(coluna))
    linha = conn.execute(consulta, [valor, ignorar_id]).fetchone()
    return linha["id"] if linha else None


def inserir_pessoa(conn: Connection, dados: dict) -> dict:
    campos = [c for c in CAMPOS_EDITAVEIS if c in dados]
    consulta = sql.SQL("INSERT INTO sirf.rf_pessoas ({}) VALUES ({}) RETURNING {}").format(
        sql.SQL(", ").join(map(sql.Identifier, campos)),
        sql.SQL(", ").join(sql.Placeholder() * len(campos)),
        _LEITURA,
    )
    return conn.execute(consulta, [dados[c] for c in campos]).fetchone()


def atualizar_pessoa(conn: Connection, pessoa_id: int, dados: dict) -> dict | None:
    campos = [c for c in CAMPOS_EDITAVEIS if c in dados]
    atribuicoes = sql.SQL(", ").join(sql.SQL("{} = %s").format(sql.Identifier(c)) for c in campos)
    consulta = sql.SQL("UPDATE sirf.rf_pessoas SET {} WHERE id = %s RETURNING {}").format(atribuicoes, _LEITURA)
    return conn.execute(consulta, [dados[c] for c in campos] + [pessoa_id]).fetchone()


def definir_ativo(conn: Connection, pessoa_id: int, ativo: bool) -> dict | None:
    consulta = sql.SQL("UPDATE sirf.rf_pessoas SET sta_ativo = %s WHERE id = %s RETURNING {}").format(_LEITURA)
    return conn.execute(consulta, ["S" if ativo else "N", pessoa_id]).fetchone()


def historico_pessoa(conn: Connection, pessoa_id: int, limite: int = 50) -> list[dict]:
    return conn.execute(
        """SELECT id, operacao, alteracoes, usuario, data_hora
             FROM sirf.rf_pessoas_historico
            WHERE pess_id = %s
            ORDER BY data_hora DESC, id DESC
            LIMIT %s""",
        [pessoa_id, limite],
    ).fetchall()


# ----------------------------------------------------------------------------
# Usuários e sessões
# ----------------------------------------------------------------------------
def obter_usuario_por_login(conn: Connection, login: str) -> dict | None:
    return conn.execute(
        """SELECT id, usua_login, usua_nome, usua_senha_hash, usua_sta_ativo
             FROM sirf.rf_usuarios WHERE usua_login = %s""",
        [login.upper()],
    ).fetchone()


def criar_sessao(conn: Connection, token_hash: str, usuario_id: int, horas: int) -> None:
    conn.execute(
        """INSERT INTO sirf.rf_sessoes (sess_token_hash, usua_id, sess_dat_expiracao)
           VALUES (%s, %s, now() + make_interval(hours => %s))""",
        [token_hash, usuario_id, horas],
    )
    conn.execute("UPDATE sirf.rf_usuarios SET usua_dat_ultimo_acesso = now() WHERE id = %s", [usuario_id])
    # Limpeza: sessões vencidas não servem para nada
    conn.execute("DELETE FROM sirf.rf_sessoes WHERE sess_dat_expiracao < now()")


def obter_usuario_da_sessao(conn: Connection, token_hash: str) -> dict | None:
    return conn.execute(
        """SELECT u.id, u.usua_login, u.usua_nome
             FROM sirf.rf_sessoes s
             JOIN sirf.rf_usuarios u ON u.id = s.usua_id
            WHERE s.sess_token_hash = %s
              AND s.sess_dat_expiracao > now()
              AND u.usua_sta_ativo = 'S'""",
        [token_hash],
    ).fetchone()


def encerrar_sessao(conn: Connection, token_hash: str) -> None:
    conn.execute("DELETE FROM sirf.rf_sessoes WHERE sess_token_hash = %s", [token_hash])


def salvar_usuario(conn: Connection, login: str, nome: str | None, senha_hash: str) -> str:
    """Cria o usuário ou troca a senha se ele já existir. Devolve 'criado' ou 'atualizado'."""
    linha = conn.execute(
        """INSERT INTO sirf.rf_usuarios (usua_login, usua_nome, usua_senha_hash)
           VALUES (%s, %s, %s)
           ON CONFLICT (usua_login) DO UPDATE
              SET usua_senha_hash = EXCLUDED.usua_senha_hash,
                  usua_nome = COALESCE(%s, sirf.rf_usuarios.usua_nome)
           RETURNING (xmax = 0) AS criado""",
        [login.upper(), nome or login.upper(), senha_hash, nome],
    ).fetchone()
    return "criado" if linha["criado"] else "atualizado"
