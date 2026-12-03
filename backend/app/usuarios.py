"""Cadastro de usuários pela linha de comando (dentro da pasta backend).

  python -m app.usuarios criar MARIA.SILVA "Maria da Silva"
  python -m app.usuarios senha ADMIN

A senha é pedida no terminal e não aparece na tela.
"""

import getpass
import sys

import psycopg
from psycopg.rows import dict_row

from . import config, repositorio, seguranca


def _pedir_senha() -> str:
    while True:
        senha = getpass.getpass("Nova senha (mínimo 8 caracteres): ")
        if len(senha) < 8:
            print("Senha muito curta.")
            continue
        if getpass.getpass("Repita a senha: ") != senha:
            print("As senhas não conferem.")
            continue
        return senha


def main(args: list[str]) -> int:
    if len(args) < 2 or args[0] not in ("criar", "senha"):
        print(__doc__)
        return 1
    comando, login = args[0], args[1].upper()
    nome = args[2] if comando == "criar" and len(args) > 2 else None

    senha_hash = seguranca.gerar_hash_senha(_pedir_senha())
    with psycopg.connect(config.DATABASE_URL, row_factory=dict_row) as conn:
        if comando == "senha" and not repositorio.obter_usuario_por_login(conn, login):
            print(f"Usuário {login} não existe. Use: python -m app.usuarios criar {login} \"Nome\"")
            return 1
        resultado = repositorio.salvar_usuario(conn, login, nome, senha_hash)
    print(f"Usuário {login} {resultado}.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
