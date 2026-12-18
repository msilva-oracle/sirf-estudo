"""Sobe o módulo Atendimento ao contribuinte para o Neon.

Ordem: (08_mobiliario.sql, só se o Neon ainda não tiver o cadastro) -> 16_atendimento.sql
       -> 18_relatorio_extrato.sql (funções do relatório Jasper RF0022103)
       -> 17_atendimento_carga_ficticia.sql (30 contribuintes FICTÍCIOS, pode rodar de novo)

Pré-requisitos no Neon: pessoas (01/03) e o financeiro (subir_financeiro_neon.py) já no ar.
Usa o mesmo backend/neon.env do subir_financeiro_neon.py.

Na pasta do projeto (C:\\Projetos\\postgress\\sirf), com a venv do backend:
    backend\\.venv\\Scripts\\python ferramentas\\subir_atendimento_neon.py
Só recriar a carga fictícia (sem mexer na view):
    backend\\.venv\\Scripts\\python ferramentas\\subir_atendimento_neon.py --so-carga
"""
import sys
import time
from pathlib import Path

import psycopg

RAIZ = Path(__file__).resolve().parent.parent
BANCO = RAIZ / "banco"
MOBILIARIO = BANCO / "08_mobiliario.sql"
VIEW = BANCO / "16_atendimento.sql"
CARGA = BANCO / "17_atendimento_carga_ficticia.sql"
RELATORIO = BANCO / "18_relatorio_extrato.sql"


def ler_url() -> str:
    arq = RAIZ / "backend" / "neon.env"
    if not arq.exists():
        sys.exit(f"Crie {arq} com a linha NEON_DATABASE_URL=... (veja subir_financeiro_neon.py).")
    for linha in arq.read_text(encoding="utf-8").splitlines():
        if linha.startswith("NEON_DATABASE_URL="):
            url = linha.split("=", 1)[1].strip().strip('"').strip("'")
            if "neon.tech" not in url:
                sys.exit("A URL não parece ser do Neon. Confira o neon.env.")
            return url
    sys.exit("neon.env sem a linha NEON_DATABASE_URL=...")


def rodar(conn, arquivo: Path) -> None:
    inicio = time.time()
    print(f"-> {arquivo.relative_to(RAIZ)} ...", end=" ", flush=True)
    conn.execute(arquivo.read_text(encoding="utf-8"))
    print(f"ok ({time.time() - inicio:.0f}s)")


def existe(conn, tabela: str) -> bool:
    return conn.execute("SELECT to_regclass(%s) IS NOT NULL", (tabela,)).fetchone()[0]


def main() -> None:
    so_carga = "--so-carga" in sys.argv
    for a in (MOBILIARIO, VIEW, CARGA, RELATORIO):
        if not a.exists():
            sys.exit(f"Arquivo não encontrado: {a}")

    with psycopg.connect(ler_url(), autocommit=True, connect_timeout=30) as conn:
        print(f"Conectado em {conn.info.host} (banco {conn.info.dbname})")
        conn.execute("SET timezone = 'America/Sao_Paulo'")

        # 1. O que já precisa estar lá
        if not existe(conn, "sirf.rf_pessoas"):
            sys.exit("Falta sirf.rf_pessoas no Neon (scripts 01 e 03). Suba as pessoas primeiro.")
        if not existe(conn, "sirf_financeiro.rf_parcelas"):
            sys.exit("Falta o financeiro no Neon. Rode antes: ferramentas\\subir_financeiro_neon.py")
        pj, pf = conn.execute(
            "SELECT count(*) FILTER (WHERE pess_tip_pessoa = 'J' AND pess_num_cgc IS NOT NULL), "
            "       count(*) FILTER (WHERE pess_tip_pessoa = 'F' AND pess_num_cpf IS NOT NULL) "
            "FROM sirf.rf_pessoas WHERE sta_ativo = 'S'").fetchone()
        if pj < 20 or pf < 10:
            sys.exit(f"A carga fictícia precisa de 20 pessoas jurídicas e 10 físicas ativas; o Neon tem {pj} e {pf}.")

        # 2. Cadastro mobiliário (08): só se ainda não existir; se existir pela metade, para
        tem_cadastro = existe(conn, "sirf.rf_cadastro_unico")
        tem_mobiliario = existe(conn, "sirf.il_contribuintes") or existe(conn, "sirf.il_atividades")
        if not tem_cadastro and tem_mobiliario:
            sys.exit("O Neon tem parte do mobiliário (il_contribuintes/il_atividades) mas não tem "
                     "sirf.rf_cadastro_unico. Confira antes de seguir: o 08_mobiliario.sql não pode rodar por cima.")
        if not tem_cadastro and not so_carga:
            rodar(conn, MOBILIARIO)

        # 3. View, função de ressalvas e índice do atendimento; depois a carga fictícia
        if not so_carga:
            rodar(conn, VIEW)
            rodar(conn, RELATORIO)
        rodar(conn, CARGA)

        print("\nConferência:")
        for tipo, qtd, com_ressalva in conn.execute(
                "SELECT v.tipo, count(*), count(*) FILTER (WHERE sirf.fn_atendimento_ressalvas(v.cuni_id) IS NOT NULL) "
                "FROM sirf.vw_atendimento_cadastros v JOIN sirf.rf_cadastro_unico c ON c.id = v.cuni_id "
                "WHERE c.cuni_nom_usuario_inclusao = 'CARGA_FICTICIA' GROUP BY v.tipo ORDER BY 1"):
            print(f"  {tipo}: {qtd} cadastros ({com_ressalva} com ressalva)")

        exemplo = conn.execute(
            "SELECT v.cuni_id, v.inscricao, v.nome FROM sirf.vw_atendimento_cadastros v "
            "JOIN sirf.rf_cadastro_unico c ON c.id = v.cuni_id "
            "WHERE c.cuni_nom_usuario_inclusao = 'CARGA_FICTICIA' ORDER BY v.cuni_id LIMIT 1").fetchone()
        if exemplo:
            conn.execute("SELECT set_config('app.usuario', 'TESTE', false)")
            total = conn.execute(
                "SELECT count(*), coalesce(sum(vlr_total), 0) FROM sirf_financeiro.debitos(%s, sirf_financeiro.agora())",
                (exemplo[0],)).fetchone()
            if existe(conn, "sirf.rf_contribuintes_locais"):
                cab = conn.execute("SELECT total_deb, total_susp FROM sirf.fn_extrato_cabecalho(%s, current_date)",
                                   (exemplo[0],)).fetchone()
                print(f"Relatório RF0022103 para esse cadastro: {cab[0]} lançamentos, {cab[1]} suspensos")
            print(f"\nExemplo para testar na tela: inscrição {exemplo[1]} ({exemplo[2]}), "
                  f"cadastro {exemplo[0]}: {total[0]} parcelas, R$ {total[1]:.2f} (antes do filtro da tela)")


if __name__ == "__main__":
    main()
