"""Cadastro de sistemas clientes da API (OAuth2), pela linha de comando, dentro da pasta backend.

  python -m app.api_clientes criar NFE "Sistema NFS-e" indicadores:ler,assistente:perguntar
  python -m app.api_clientes listar
  python -m app.api_clientes novo-secret NFE
  python -m app.api_clientes escopos NFE indicadores:ler
  python -m app.api_clientes desativar NFE
  python -m app.api_clientes ativar NFE

Escopos: indicadores:ler, assistente:perguntar, notificacoes:enviar

O client_secret aparece UMA VEZ só, na criação ou no novo-secret. Guarde num lugar seguro.
Para usar no Neon, defina DATABASE_URL com a connection string antes de rodar.
"""

import sys

import psycopg
from psycopg.rows import dict_row

from . import config, oauth


def _mostrar_credenciais(sigla: str, client_id: str, client_secret: str) -> None:
    print(f"\nCliente {sigla}")
    print(f"  client_id:     {client_id}")
    print(f"  client_secret: {client_secret}")
    print("\nGuarde o client_secret agora: ele não aparece de novo.\n")


def main(args: list[str]) -> int:
    if not args or args[0] not in ("criar", "listar", "novo-secret", "escopos", "desativar", "ativar"):
        print(__doc__)
        return 1
    comando = args[0]

    try:
        with psycopg.connect(config.DATABASE_URL, row_factory=dict_row) as conn:
            if comando == "listar":
                for c in oauth.listar_clientes(conn):
                    print(f"{c['sigla']:<12} {c['ativo']}  {c['client_id']}  [{c['escopos']}]  "
                          f"{c['nome']}  último token: {c['ultimo_token'] or '-'}")
                return 0

            if len(args) < 2:
                print(__doc__)
                return 1
            sigla = args[1].upper()

            if comando == "criar":
                if len(args) < 4:
                    print('Uso: python -m app.api_clientes criar SIGLA "Nome" escopo1,escopo2')
                    return 1
                client_id, client_secret = oauth.criar_cliente(conn, sigla, args[2], args[3].split(","))
                _mostrar_credenciais(sigla, client_id, client_secret)
                return 0

            if comando == "novo-secret":
                resultado = oauth.trocar_secret(conn, sigla)
                if resultado:
                    _mostrar_credenciais(sigla, *resultado)
                    print("O secret antigo e os tokens em uso deixaram de valer.")
            elif comando == "escopos":
                if len(args) < 3:
                    print("Uso: python -m app.api_clientes escopos SIGLA escopo1,escopo2")
                    return 1
                resultado = oauth.alterar_escopos(conn, sigla, args[2].split(","))
                if resultado:
                    print(f"Escopos de {sigla} alterados (valem para os próximos tokens).")
            else:
                resultado = oauth.alterar_situacao(conn, sigla, comando == "ativar")
                if resultado:
                    print(f"Cliente {sigla} {'ativado' if comando == 'ativar' else 'desativado (tokens derrubados)'}.")

            if not resultado:
                print(f"Cliente {sigla} não existe. Veja: python -m app.api_clientes listar")
                return 1
            return 0
    except ValueError as erro:
        print(erro)
        return 1
    except psycopg.errors.UniqueViolation:
        print(f"Já existe um cliente com a sigla {args[1].upper()}.")
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
