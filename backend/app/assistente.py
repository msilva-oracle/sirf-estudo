"""Assistente de IA (Gemini) que responde perguntas sobre o cadastro de Pessoas.

Como funciona:
  1. O usuário pergunta em português ("quantas empresas têm CNPJ alfanumérico?").
  2. O Gemini decide qual FERRAMENTA chamar (as funções abaixo) e com quais filtros.
  3. A ferramenta roda um SELECT fixo e parametrizado no PostgreSQL e devolve o resultado.
  4. O Gemini lê o resultado e escreve a resposta.

Segurança (decisões de arquitetura):
  * O modelo NUNCA escreve SQL: só escolhe entre consultas prontas, com parâmetros.
  * A transação do chat é somente leitura (SET TRANSACTION READ ONLY).
  * As ferramentas não devolvem telefone, e-mail nem endereço, só o necessário.
  * A chave do Gemini fica na variável de ambiente GEMINI_API_KEY, nunca no código.
"""

import logging
import re

import psycopg
from psycopg import Connection
from psycopg.rows import dict_row

from . import config

INSTRUCOES = """Você é o assistente do SIRF, sistema tributário de uma prefeitura.
Responda em português do Brasil, de forma curta e direta.
Use SEMPRE as ferramentas para obter dados do cadastro de Pessoas; nunca invente números ou nomes.
Pessoa física tem CPF (tipo F); pessoa jurídica tem CNPJ (tipo J).
CNPJ alfanumérico é o CNPJ que tem letras (novo padrão da Receita Federal).
Se a pergunta não for sobre o cadastro de Pessoas, diga educadamente que só responde sobre ele."""


log = logging.getLogger("sirf.assistente")

# Erros em que vale tentar o próximo modelo da lista:
# 404 = modelo aposentado/inexistente, 429 = cota esgotada, 500/503 = Google instável
CODIGOS_TROCA_MODELO = {404, 429, 500, 503}


class ErroAssistente(Exception):
    pass


def _ferramentas(conn: Connection):
    """Cria as ferramentas ligadas à conexão desta requisição."""

    def resumo_cadastro() -> dict:
        """Totais do cadastro de Pessoas: quantidade de pessoas físicas e jurídicas,
        ativas e inativas, e quantas empresas têm CNPJ alfanumérico."""
        return conn.execute("""
            SELECT count(*)                                              AS total,
                   count(*) FILTER (WHERE pess_tip_pessoa = 'F')         AS fisicas,
                   count(*) FILTER (WHERE pess_tip_pessoa = 'J')         AS juridicas,
                   count(*) FILTER (WHERE sta_ativo = 'S')               AS ativas,
                   count(*) FILTER (WHERE sta_ativo = 'N')               AS inativas,
                   count(*) FILTER (WHERE pess_num_cgc ~ '[A-Z]')        AS cnpj_alfanumerico,
                   count(*) FILTER (WHERE sta_servidor = 'S')            AS servidores
              FROM sirf.rf_pessoas""").fetchone()

    def buscar_pessoas(nome: str = "", documento: str = "", tipo: str = "",
                       somente_cnpj_alfanumerico: bool = False, limite: int = 10) -> dict:
        """Busca pessoas no cadastro.

        Args:
            nome: parte do nome ou razão social (opcional).
            documento: CPF ou CNPJ, com ou sem máscara (opcional).
            tipo: 'F' para pessoa física, 'J' para jurídica, vazio para todas.
            somente_cnpj_alfanumerico: true para trazer só empresas com CNPJ com letras.
            limite: quantas pessoas devolver, de 1 a 20.
        """
        condicoes, params = [], []
        if nome.strip():
            condicoes.append("pess_nom_pessoa ILIKE %s")
            params.append(f"%{nome.strip()}%")
        doc = re.sub(r"[^0-9A-Za-z]", "", documento or "").upper()
        if doc:
            condicoes.append("(pess_num_cpf = %s OR pess_num_cgc = %s)")
            params += [doc, doc.zfill(14)]
        if tipo.upper() in ("F", "J"):
            condicoes.append("pess_tip_pessoa = %s")
            params.append(tipo.upper())
        if somente_cnpj_alfanumerico:
            condicoes.append("pess_num_cgc ~ '[A-Z]'")
        onde = (" WHERE " + " AND ".join(condicoes)) if condicoes else ""
        limite = max(1, min(int(limite or 10), 20))
        linhas = conn.execute(
            f"""SELECT id AS codigo, pess_nom_pessoa AS nome, pess_tip_pessoa AS tipo,
                       coalesce(pess_num_cpf, pess_num_cgc) AS documento,
                       sta_ativo AS ativo, count(*) OVER () AS total
                  FROM sirf.rf_pessoas{onde}
                 ORDER BY pess_nom_pessoa
                 LIMIT %s""",
            params + [limite],
        ).fetchall()
        total = linhas[0]["total"] if linhas else 0
        for linha in linhas:
            del linha["total"]
        return {"total_encontrado": total, "mostrando": len(linhas), "pessoas": linhas}

    return [resumo_cadastro, buscar_pessoas]


def perguntar(pergunta: str, historico: list[dict]) -> str:
    if not config.GEMINI_API_KEY:
        raise ErroAssistente("O assistente não está configurado: falta a variável GEMINI_API_KEY.")

    from google import genai
    from google.genai import types

    conteudos = []
    for item in historico[-10:]:  # só as últimas mensagens, para economizar tokens
        papel = "model" if item.get("papel") == "assistente" else "user"
        conteudos.append(types.Content(role=papel, parts=[types.Part(text=str(item.get("texto", ""))[:2000])]))
    conteudos.append(types.Content(role="user", parts=[types.Part(text=pergunta)]))

    cliente = genai.Client(api_key=config.GEMINI_API_KEY)
    # Conexão própria e SOMENTE LEITURA: mesmo que algo dê errado, o chat não consegue alterar o banco
    with psycopg.connect(config.DATABASE_URL, row_factory=dict_row) as conn:
        conn.read_only = True
        return _gerar(cliente, types, conn, conteudos)


def _gerar(cliente, types, conn: Connection, conteudos: list) -> str:
    """Tenta os modelos em ordem (GEMINI_MODELOS). Se um sair do ar ou estourar a cota, passa para o próximo."""
    from google.genai import errors

    configuracao = types.GenerateContentConfig(
        system_instruction=INSTRUCOES,
        tools=_ferramentas(conn),  # o SDK chama as funções sozinho (function calling automático)
        temperature=0.2,
    )
    for modelo in config.GEMINI_MODELOS:
        try:
            resposta = cliente.models.generate_content(model=modelo, contents=conteudos, config=configuracao)
            log.info("Assistente respondeu com o modelo %s", modelo)
            return (resposta.text or "").strip() or "Não consegui montar uma resposta. Tente perguntar de outro jeito."
        except errors.APIError as erro:
            # O detalhe técnico vai só para o log do servidor (Render > Logs), nunca para a tela
            log.warning("Modelo %s falhou (%s): %s", modelo, erro.code, erro.message)
            if erro.code in CODIGOS_TROCA_MODELO:
                continue
            raise ErroAssistente("O assistente está indisponível no momento. Avise o suporte.") from erro
        except Exception as erro:
            log.exception("Falha inesperada no assistente com o modelo %s", modelo)
            raise ErroAssistente("O assistente está indisponível no momento. Tente de novo em instantes.") from erro

    raise ErroAssistente("Nenhum modelo de IA respondeu agora (cota ou instabilidade). Tente de novo mais tarde.")
