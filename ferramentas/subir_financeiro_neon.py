"""Sobe o financeiro (porte da PKG_OPERACOES) para o Neon.

Ordem: 05_financeiro_tabelas.sql -> 07_financeiro_operacoes.sql -> dados_locais/06_financeiro_dados.sql
Opcional: --cenario roda banco/testes/financeiro_cenario.sql (dados FICTICIOS, apaga as parcelas).

Antes de rodar:
  1. Crie o arquivo backend/neon.env com UMA linha (ele ja esta no .gitignore por causa do *.env):
       NEON_DATABASE_URL=postgresql://usuario:senha@host.neon.tech/neondb?sslmode=require
     (copie a connection string do painel do Neon; nao cole no chat)
  2. Na pasta do projeto (C:\\Projetos\\postgress\\sirf), com a venv do backend:
       backend\\.venv\\Scripts\\python ferramentas\\subir_financeiro_neon.py
     Para recriar do zero (apaga o schema sirf_financeiro no Neon):
       backend\\.venv\\Scripts\\python ferramentas\\subir_financeiro_neon.py --recriar --cenario
"""
import sys
import time
from pathlib import Path

import psycopg

RAIZ = Path(__file__).resolve().parent.parent
BANCO = RAIZ / "banco"
ARQUIVOS = [
    BANCO / "05_financeiro_tabelas.sql",
    BANCO / "07_financeiro_operacoes.sql",
    BANCO / "dados_locais" / "06_financeiro_dados.sql",
]
CENARIO = BANCO / "testes" / "financeiro_cenario.sql"


def ler_url() -> str:
    arq = RAIZ / "backend" / "neon.env"
    if not arq.exists():
        sys.exit(f"Crie {arq} com a linha NEON_DATABASE_URL=... (veja o topo deste script).")
    for linha in arq.read_text(encoding="utf-8").splitlines():
        if linha.startswith("NEON_DATABASE_URL="):
            url = linha.split("=", 1)[1].strip().strip('"').strip("'")
            if "neon.tech" not in url:
                sys.exit("A URL nao parece ser do Neon. Confira o neon.env.")
            return url
    sys.exit("neon.env sem a linha NEON_DATABASE_URL=...")


def rodar(conn, arquivo: Path) -> None:
    inicio = time.time()
    print(f"-> {arquivo.relative_to(RAIZ)} ...", end=" ", flush=True)
    sql = arquivo.read_text(encoding="utf-8")
    conn.execute(sql)  # sem parametros: o psycopg manda o arquivo inteiro de uma vez
    print(f"ok ({time.time() - inicio:.0f}s)")


def main() -> None:
    recriar = "--recriar" in sys.argv
    cenario = "--cenario" in sys.argv
    for a in ARQUIVOS:
        if not a.exists():
            sys.exit(f"Arquivo nao encontrado: {a}")

    with psycopg.connect(ler_url(), autocommit=True, connect_timeout=30) as conn:
        host = conn.info.host
        print(f"Conectado em {host} (banco {conn.info.dbname})")

        existe = conn.execute(
            "SELECT count(*) FROM pg_tables WHERE schemaname = 'sirf_financeiro'").fetchone()[0]
        if existe and not recriar:
            sys.exit(f"O schema sirf_financeiro ja existe no Neon ({existe} tabelas). "
                     "Use --recriar para apagar e subir de novo.")
        if existe and recriar:
            if input("Vai APAGAR o schema sirf_financeiro no Neon. Digite RECRIAR para seguir: ") != "RECRIAR":
                sys.exit("Cancelado.")
            conn.execute("DROP SCHEMA sirf_financeiro CASCADE")
            print("Schema sirf_financeiro apagado.")

        # O porte usa a hora local (sysdate -> agora()): fuso de Sao Paulo para este usuario
        try:
            conn.execute("ALTER ROLE CURRENT_USER SET timezone = 'America/Sao_Paulo'")
        except psycopg.Error as e:
            print(f"Aviso: nao deu para fixar o fuso no usuario ({e.diag.message_primary}).")
        conn.execute("SET timezone = 'America/Sao_Paulo'")

        for a in ARQUIVOS:
            rodar(conn, a)
        if cenario:
            rodar(conn, CENARIO)

        print("\nConferencia:")
        for titulo, sql in [
            ("funcoes", "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                        "WHERE n.nspname = 'sirf_financeiro'"),
            ("tabelas", "SELECT count(*) FROM pg_tables WHERE schemaname = 'sirf_financeiro'"),
            ("rubricas", "SELECT count(*) FROM sirf_financeiro.rf_rubricas"),
            ("indices de correcao", "SELECT count(*) FROM sirf_financeiro.rf_indice_correcao"),
        ]:
            print(f"  {titulo}: {conn.execute(sql).fetchone()[0]}")

        if cenario:
            print("\nDebitos do contribuinte ficticio 900001 em 18/12/2026:")
            conn.execute("SELECT set_config('app.usuario', 'TESTE', false)")
            for r in conn.execute(
                    "SELECT id, exercicio, fase, vlr_parcela, vlr_correcao, vlr_multa, vlr_juros, vlr_total "
                    "FROM sirf_financeiro.debitos(900001, timestamp '2026-12-18') ORDER BY id"):
                print("  ", r)
            print("Esperado (mesmo calculo do teste): parcela 1 = 1496.26, 2 = 649.19, 3 = 300.00, 4 = 1719.24")


if __name__ == "__main__":
    main()
