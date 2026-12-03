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

# Assistente de IA (Gemini). A chave vem do Google AI Studio e fica só no .env / no painel do Render.
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")
# Lista em ordem de preferência; se um modelo for aposentado ou estourar a cota, usa o próximo.
# Para trocar sem mexer no código: variável GEMINI_MODELOS no Render, separada por vírgula.
GEMINI_MODELOS = [m.strip() for m in os.environ.get(
    "GEMINI_MODELOS", "gemini-3.5-flash-lite,gemini-3.5-flash,gemini-2.5-flash-lite"
).split(",") if m.strip()]
