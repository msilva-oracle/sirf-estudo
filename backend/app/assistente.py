"""Assistente de IA que responde perguntas sobre o cadastro de Pessoas.

Como funciona:
  1. O usuário pergunta em português ("quantas empresas têm CNPJ alfanumérico?").
  2. O modelo decide qual FERRAMENTA chamar (as funções abaixo) e com quais filtros.
  3. A ferramenta roda um SELECT fixo e parametrizado no PostgreSQL e devolve o resultado.
  4. O modelo lê o resultado e escreve a resposta.

Provedores (config.IA_MODELOS, lista "provedor:modelo" em ordem de preferência):
  * gemini     -> SDK do Google (google-genai); o SDK chama as ferramentas sozinho.
  * openrouter -> API do OpenRouter (formato OpenAI); o laço de ferramentas é feito aqui.
  Se um modelo sair do ar, estourar a cota ou o provedor não tiver chave, passa para o próximo.

Segurança (decisões de arquitetura):
  * O modelo NUNCA escreve SQL: só escolhe entre consultas prontas, com parâmetros.
  * A transação do chat é somente leitura (conn.read_only).
  * As ferramentas não devolvem telefone, e-mail nem endereço, só o necessário.
  * As chaves ficam nas variáveis GEMINI_API_KEY / OPENROUTER_API_KEY, nunca no código.
"""

import json
import logging
import re
from decimal import Decimal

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

# Perfil PÚBLICO: o atendente virtual do WhatsApp. Ninguém está identificado ali,
# então ele não vê dados de nenhum contribuinte (só a ferramenta de totais do cadastro).
INSTRUCOES_PUBLICO = """Você é o atendente virtual da Prefeitura Modelo no WhatsApp (sistema SIRF).
Responda em português do Brasil, com cordialidade, em no máximo 3 frases curtas, sem markdown.
Você NÃO tem acesso a dados de nenhum contribuinte: não peça, não comente e não confirme CPF, CNPJ,
nomes, débitos, parcelamentos, certidões ou cadastro de uma pessoa ou empresa.
Você pode: cumprimentar, explicar o que faz e informar números gerais do cadastro (use a ferramenta).
Nunca invente informação.
Quando a pessoa pedir algo que você não pode ou não sabe responder (dados pessoais, débitos, segunda via,
certidões, reclamações, assuntos fora do SIRF) ou pedir para falar com uma pessoa, responda começando
exatamente com [ATENDENTE] e, depois, uma frase curta avisando que um atendente vai continuar o atendimento."""

PERFIS = {
    "interno": (INSTRUCOES, ("resumo_cadastro", "buscar_pessoas")),
    "publico": (INSTRUCOES_PUBLICO, ("resumo_cadastro",)),
}


log = logging.getLogger("sirf.assistente")


OPENROUTER_URL = "https://openrouter.ai/api/v1/chat/completions"
MAX_RODADAS_FERRAMENTAS = 5   # trava contra modelo que fica chamando ferramenta sem parar


class ErroAssistente(Exception):
    pass


class _ErroProvedor(Exception):
    """Falha de um provedor/modelo (cota, sem crédito, modelo aposentado, sem suporte a ferramentas,
    chave errada, instabilidade...). Em qualquer caso o assistente tenta o próximo da lista."""

    def __init__(self, mensagem: str, codigo: int | None = None):
        super().__init__(mensagem)
        self.codigo = codigo


# ----------------------------------------------------------------------------
# Ferramentas (as mesmas para qualquer provedor)
# ----------------------------------------------------------------------------
def _ferramentas(conn: Connection):
    """Cria as ferramentas ligadas à conexão desta requisição."""

    def resumo_cadastro() -> dict:
        """Totais do cadastro de Pessoas: quantidade de pessoas físicas e jurídicas,
        ativas e inativas, e quantas empresas têm CNPJ alfanumérico."""
        # Mesma função do banco usada pela API de integração: os dois sempre dão o mesmo número
        return conn.execute("SELECT * FROM sirf.fn_indicadores_pessoas()").fetchone()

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
        if (nome or "").strip():
            condicoes.append("pess_nom_pessoa ILIKE %s")
            params.append(f"%{nome.strip()}%")
        doc = re.sub(r"[^0-9A-Za-z]", "", documento or "").upper()
        if doc:
            condicoes.append("(pess_num_cpf = %s OR pess_num_cgc = %s)")
            params += [doc, doc.zfill(14)]
        if (tipo or "").upper() in ("F", "J"):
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


# Descrição das ferramentas no formato OpenAI (usado pelo OpenRouter).
# O Gemini lê direto das funções acima; aqui é preciso escrever o "contrato" à mão.
# Ao criar uma ferramenta nova: acrescentar a função em _ferramentas E o esquema aqui.
ESQUEMAS_OPENAI = [
    {
        "type": "function",
        "function": {
            "name": "resumo_cadastro",
            "description": "Totais do cadastro de Pessoas: quantidade de pessoas físicas e jurídicas, "
                           "ativas e inativas, servidores e quantas empresas têm CNPJ alfanumérico.",
            "parameters": {"type": "object", "properties": {}},
        },
    },
    {
        "type": "function",
        "function": {
            "name": "buscar_pessoas",
            "description": "Busca pessoas no cadastro por nome, documento ou tipo. "
                           "Devolve código, nome, tipo, documento e se está ativa.",
            "parameters": {
                "type": "object",
                "properties": {
                    "nome": {"type": "string", "description": "Parte do nome ou razão social."},
                    "documento": {"type": "string", "description": "CPF ou CNPJ, com ou sem máscara."},
                    "tipo": {"type": "string", "enum": ["", "F", "J"],
                             "description": "'F' pessoa física, 'J' jurídica, vazio para todas."},
                    "somente_cnpj_alfanumerico": {"type": "boolean",
                                                  "description": "true para só empresas com CNPJ com letras."},
                    "limite": {"type": "integer", "minimum": 1, "maximum": 20,
                               "description": "Quantas pessoas devolver (1 a 20)."},
                },
            },
        },
    },
]


# ----------------------------------------------------------------------------
# Entrada principal
# ----------------------------------------------------------------------------
def perguntar(pergunta: str, historico: list[dict], perfil: str = "interno") -> dict:
    """Devolve {"resposta": texto, "modelo": "provedor:modelo"}."""
    candidatos = _modelos_disponiveis()
    if not candidatos:
        raise ErroAssistente("O assistente não está configurado: falta GEMINI_API_KEY ou OPENROUTER_API_KEY.")

    # Só as últimas mensagens, para economizar tokens. Cada provedor converte para o seu formato.
    mensagens = [{"papel": "assistente" if m.get("papel") == "assistente" else "usuario",
                  "texto": str(m.get("texto", ""))[:2000]} for m in historico[-10:]]
    mensagens.append({"papel": "usuario", "texto": pergunta})

    # Conexão própria e SOMENTE LEITURA: mesmo que algo dê errado, o chat não consegue alterar o banco
    with psycopg.connect(config.DATABASE_URL, row_factory=dict_row) as conn:
        conn.read_only = True
        instrucoes, permitidas = PERFIS[perfil]
        ferramentas = [f for f in _ferramentas(conn) if f.__name__ in permitidas]
        return _responder(candidatos, ferramentas, mensagens, instrucoes)


def _modelos_disponiveis() -> list[tuple[str, str]]:
    """IA_MODELOS filtrado pelos provedores que têm chave configurada."""
    chaves = {"gemini": config.GEMINI_API_KEY, "openrouter": config.OPENROUTER_API_KEY}
    disponiveis = []
    for provedor, modelo in config.IA_MODELOS:
        if provedor not in chaves:
            log.warning("Provedor desconhecido em IA_MODELOS: %s (ignorado)", provedor)
        elif chaves[provedor]:
            disponiveis.append((provedor, modelo))
    return disponiveis


def _responder(candidatos, ferramentas, mensagens, instrucoes: str = INSTRUCOES) -> dict:
    """Tenta os modelos em ordem. Se um falhar de um jeito "passageiro", passa para o próximo."""
    executores = {"gemini": _gemini, "openrouter": _openrouter}
    for provedor, modelo in candidatos:
        try:
            texto = executores[provedor](modelo, ferramentas, mensagens, instrucoes)
            log.info("Assistente respondeu com %s:%s", provedor, modelo)
            return {
                "resposta": (texto or "").strip() or "Não consegui montar uma resposta. Tente perguntar de outro jeito.",
                "modelo": f"{provedor}:{modelo}",
            }
        except _ErroProvedor as erro:
            # O detalhe técnico vai só para o log do servidor (Render > Logs), nunca para a tela
            log.warning("%s:%s falhou (%s): %s", provedor, modelo, erro.codigo, erro)
        except Exception:
            log.exception("Falha inesperada no assistente com %s:%s", provedor, modelo)
        # tenta o próximo; se todos falharem, cai na mensagem abaixo

    raise ErroAssistente("Nenhum modelo de IA respondeu agora (cota ou instabilidade). Tente de novo mais tarde.")


# ----------------------------------------------------------------------------
# Gemini (SDK google-genai, function calling automático)
# ----------------------------------------------------------------------------
def _gemini(modelo: str, ferramentas, mensagens: list[dict], instrucoes: str = INSTRUCOES) -> str:
    from google import genai
    from google.genai import errors, types

    conteudos = [types.Content(role="model" if m["papel"] == "assistente" else "user",
                               parts=[types.Part(text=m["texto"])]) for m in mensagens]
    configuracao = types.GenerateContentConfig(
        system_instruction=instrucoes,
        tools=ferramentas,   # o SDK chama as funções sozinho
        temperature=0.2,
    )
    try:
        cliente = genai.Client(api_key=config.GEMINI_API_KEY)
        resposta = cliente.models.generate_content(model=modelo, contents=conteudos, config=configuracao)
    except errors.APIError as erro:
        raise _ErroProvedor(erro.message or str(erro), erro.code) from erro
    return resposta.text or ""


# ----------------------------------------------------------------------------
# OpenRouter (API no formato OpenAI; o laço de ferramentas é feito aqui)
# ----------------------------------------------------------------------------
def _openrouter(modelo: str, ferramentas, mensagens: list[dict], instrucoes: str = INSTRUCOES) -> str:
    por_nome = {f.__name__: f for f in ferramentas}
    conversa = [{"role": "system", "content": instrucoes}]
    conversa += [{"role": "assistant" if m["papel"] == "assistente" else "user", "content": m["texto"]}
                 for m in mensagens]

    for _ in range(MAX_RODADAS_FERRAMENTAS):
        dados = _post_openrouter({
            "model": modelo,
            "messages": conversa,
            # Só o "contrato" das ferramentas liberadas para este perfil
            "tools": [e for e in ESQUEMAS_OPENAI if e["function"]["name"] in por_nome],
            "temperature": 0.2,
        })
        if dados.get("error"):   # o OpenRouter às vezes devolve 200 com o erro do fornecedor dentro
            erro = dados["error"]
            codigo = erro.get("code") if isinstance(erro.get("code"), int) else None
            raise _ErroProvedor(str(erro.get("message", erro)), codigo)

        mensagem = (dados.get("choices") or [{}])[0].get("message") or {}
        chamadas = mensagem.get("tool_calls") or []
        if not chamadas:
            return mensagem.get("content") or ""

        # O modelo pediu ferramentas: executa cada uma e devolve o resultado para ele continuar
        conversa.append({"role": "assistant", "content": mensagem.get("content") or "", "tool_calls": chamadas})
        for chamada in chamadas:
            nome = chamada.get("function", {}).get("name", "")
            resultado = _executar_ferramenta(por_nome, nome, chamada.get("function", {}).get("arguments"))
            conversa.append({
                "role": "tool",
                "tool_call_id": chamada.get("id", ""),
                "name": nome,
                "content": json.dumps(resultado, ensure_ascii=False, default=_json_padrao),
            })

    raise _ErroProvedor(f"passou de {MAX_RODADAS_FERRAMENTAS} rodadas de ferramentas sem responder")


def _executar_ferramenta(por_nome: dict, nome: str, argumentos_json) -> dict:
    """Roda a ferramenta pedida. Erros viram {"erro": ...} para o modelo poder se corrigir."""
    funcao = por_nome.get(nome)
    if funcao is None:
        return {"erro": f"Ferramenta '{nome}' não existe. Use: {', '.join(por_nome)}."}
    try:
        argumentos = json.loads(argumentos_json) if argumentos_json else {}
        if not isinstance(argumentos, dict):
            raise ValueError("argumentos devem ser um objeto JSON")
        log.info("Ferramenta %s(%s)", nome, argumentos)
        return funcao(**argumentos)
    except (ValueError, TypeError) as erro:   # JSON inválido ou parâmetro que não existe
        return {"erro": f"Parâmetros inválidos para {nome}: {erro}"}


def _post_openrouter(payload: dict) -> dict:
    import httpx   # já vem junto com o google-genai

    try:
        resposta = httpx.post(
            OPENROUTER_URL,
            json=payload,
            headers={
                "Authorization": f"Bearer {config.OPENROUTER_API_KEY}",
                "X-Title": "SIRF estudo",   # aparece no painel do OpenRouter (Activity)
            },
            timeout=60,
        )
    except httpx.HTTPError as erro:   # sem rede, timeout...
        raise _ErroProvedor(f"falha de rede: {erro}") from erro
    if resposta.status_code != 200:
        raise _ErroProvedor(resposta.text[:500], resposta.status_code)
    return resposta.json()


def _json_padrao(valor):
    """Tipos do banco que o json não conhece (Decimal, datas)."""
    if isinstance(valor, Decimal):
        return float(valor)
    return str(valor)
