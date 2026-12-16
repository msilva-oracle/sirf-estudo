"""Configuração lida de variáveis de ambiente ou do arquivo backend/.env."""

import os
from pathlib import Path

_ARQUIVO_ENV = Path(__file__).resolve().parent.parent / ".env"

if _ARQUIVO_ENV.exists():
    for linha in _ARQUIVO_ENV.read_text(encoding="utf-8").splitlines():
        linha = linha.strip()
        if linha and not linha.startswith("#") and "=" in linha:
            chave, valor = linha.split("=", 1)
            os.environ.setdefault(chave.strip(), valor.strip())

DATABASE_URL = os.environ.get("DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/sirf")

# Quanto tempo o usuário fica logado sem precisar entrar de novo
SESSAO_HORAS = int(os.environ.get("SIRF_SESSAO_HORAS", "8"))

ORIGENS_PERMITIDAS = [
    origem.strip()
    for origem in os.environ.get("SIRF_ORIGENS", "http://localhost:5173,http://127.0.0.1:5173").split(",")
    if origem.strip()
]

# API de integração (OAuth2 client credentials): validade do token, em segundos (padrão 1 hora, como no ORDS)
OAUTH_VALIDADE_SEGUNDOS = int(os.environ.get("SIRF_OAUTH_VALIDADE", "3600"))

# Central de comunicação (serviço Node). Depois de pôr uma mensagem na fila, a API chama
# POST {COMUNICACAO_URL}/processar para acordar o serviço (no Render gratuito ele dorme).
COMUNICACAO_URL = os.environ.get("COMUNICACAO_URL", "").rstrip("/")
COMUNICACAO_CHAVE = os.environ.get("COMUNICACAO_CHAVE", "")

# Chatbot do WhatsApp (atendente virtual). S = ligado, N = desligado (tudo cai na tela de conversas).
CHATBOT_WHATSAPP = os.environ.get("CHATBOT_WHATSAPP", "N").strip().upper() == "S"
# Depois que um atendente responde pela tela, o robô fica quieto naquela conversa por este tempo
CHATBOT_PAUSA_HUMANO_MINUTOS = int(os.environ.get("CHATBOT_PAUSA_HUMANO_MINUTOS", "120"))

# ----------------------------------------------------------------------------
# Assistente de IA
# As chaves ficam só no .env / no painel do Render, nunca no código.
# ----------------------------------------------------------------------------
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")          # https://aistudio.google.com/apikey
OPENROUTER_API_KEY = os.environ.get("OPENROUTER_API_KEY", "")  # https://openrouter.ai/keys

# Modelos do Gemini (mantido para compatibilidade com o .env e o Render antigos)
GEMINI_MODELOS = [m.strip() for m in os.environ.get(
    "GEMINI_MODELOS", "gemini-3.5-flash-lite,gemini-3.5-flash,gemini-2.5-flash-lite"
).split(",") if m.strip()]

# Modelos do OpenRouter, no formato "fornecedor/modelo" (ex.: deepseek/deepseek-chat).
# Escolha em https://openrouter.ai/models filtrando por "Tools" (o chat precisa de ferramentas).
OPENROUTER_MODELOS = [m.strip() for m in os.environ.get("OPENROUTER_MODELOS", "").split(",") if m.strip()]


def _lista_ia() -> list[tuple[str, str]]:
    """Ordem em que o assistente tenta os modelos: lista de (provedor, modelo).

    IA_MODELOS manda em tudo, ex.:
        IA_MODELOS=openrouter:deepseek/deepseek-chat,gemini:gemini-3.5-flash-lite
    Sem IA_MODELOS: primeiro os do Gemini, depois os do OpenRouter.
    Provedor sem chave configurada é pulado automaticamente.
    """
    texto = os.environ.get("IA_MODELOS", "").strip()
    if not texto:
        return [("gemini", m) for m in GEMINI_MODELOS] + [("openrouter", m) for m in OPENROUTER_MODELOS]
    lista = []
    for item in texto.split(","):
        provedor, _, modelo = item.strip().partition(":")   # só o 1o ":" separa (modelo pode ter ":free")
        if provedor and modelo:
            lista.append((provedor.strip().lower(), modelo.strip()))
    return lista


IA_MODELOS = _lista_ia()
