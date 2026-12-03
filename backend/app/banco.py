"""Conexão com o PostgreSQL. Cada requisição usa uma transação própria."""

import psycopg
from psycopg.rows import dict_row

from . import config


def conexao():
    """Dependência do FastAPI.

    O bloco `with` faz COMMIT se a requisição terminar bem e ROLLBACK se der erro,
    então nenhuma regra precisa chamar commit manualmente.
    """
    with psycopg.connect(config.DATABASE_URL, row_factory=dict_row) as conn:
        yield conn
