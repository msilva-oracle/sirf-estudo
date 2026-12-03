"""Senhas e tokens de sessão, só com a biblioteca padrão do Python.

Senha: PBKDF2-SHA256 com sal aleatório e 600 mil iterações.
Formato gravado: pbkdf2_sha256$600000$<sal base64>$<hash base64>

Sessão: o navegador recebe um token aleatório; o banco guarda só o SHA-256 dele.
Se alguém copiar a tabela de sessões, não consegue usar os tokens.
"""

import base64
import hashlib
import hmac
import secrets

ALGORITMO = "pbkdf2_sha256"
ITERACOES = 600_000


def _b64(dados: bytes) -> str:
    return base64.b64encode(dados).decode("ascii")


def gerar_hash_senha(senha: str) -> str:
    sal = secrets.token_bytes(16)
    resumo = hashlib.pbkdf2_hmac("sha256", senha.encode("utf-8"), sal, ITERACOES)
    return f"{ALGORITMO}${ITERACOES}${_b64(sal)}${_b64(resumo)}"


def conferir_senha(senha: str, armazenado: str | None) -> bool:
    try:
        algoritmo, iteracoes, sal, esperado = (armazenado or "").split("$")
        if algoritmo != ALGORITMO:
            return False
        resumo = hashlib.pbkdf2_hmac("sha256", senha.encode("utf-8"),
                                     base64.b64decode(sal), int(iteracoes))
        return hmac.compare_digest(resumo, base64.b64decode(esperado))
    except (ValueError, TypeError):
        return False


# Usado quando o login não existe, para a resposta levar o mesmo tempo
# (assim não dá para descobrir quais logins existem pelo tempo de resposta)
HASH_FALSO = gerar_hash_senha(secrets.token_hex(16))


def novo_token() -> str:
    return secrets.token_urlsafe(32)


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()
