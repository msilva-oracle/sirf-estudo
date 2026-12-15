"""OAuth2 client credentials com token opaco, no mesmo modelo do ORDS.

  Cliente                                   SIRF
  -------                                   ----
  POST /oauth/token  (client_id + secret) ─►  confere o secret (hash PBKDF2)
                     ◄─ access_token          gera um texto aleatório, guarda só o SHA-256,
                        (vale 1 hora)         validade de 1 hora
  GET /api/v1/...  Bearer <token>        ─►  procura o hash do token, confere validade e escopo
  (venceu?) POST /oauth/token de novo

Erros seguem a RFC 6749: {"error": "invalid_client", "error_description": "..."}.
"""

import base64
import binascii
import logging
import secrets
from datetime import datetime, timedelta, timezone
from urllib.parse import parse_qs, unquote_plus

from psycopg import Connection

from . import config, seguranca

log = logging.getLogger("sirf.oauth")

# Escopos que a API conhece (aparecem no botão Authorize do /docs)
ESCOPOS = {
    "indicadores:ler": "Consultar indicadores do cadastro (totais de pessoas etc.)",
    "assistente:perguntar": "Fazer perguntas em português ao assistente de IA",
    "notificacoes:enviar": "Enviar e-mail, SMS e WhatsApp pela central de comunicação",
}


class ErroOAuth(Exception):
    """Erro no formato do OAuth2. status 400/401/403."""

    def __init__(self, status: int, erro: str, descricao: str):
        super().__init__(descricao)
        self.status = status
        self.erro = erro
        self.descricao = descricao


# ----------------------------------------------------------------------------
# /oauth/token
# ----------------------------------------------------------------------------
def ler_pedido_token(corpo: bytes, authorization: str | None) -> tuple[str, str, str, str | None]:
    """Lê grant_type, client_id, client_secret e scope.

    Aceita as credenciais dos dois jeitos do padrão (o ORDS usa o primeiro):
      * cabeçalho  Authorization: Basic base64(client_id:client_secret)
      * no corpo   client_id=...&client_secret=...
    """
    campos = {k: v[0] for k, v in parse_qs(corpo.decode("utf-8", "replace"), keep_blank_values=True).items()}
    grant_type = campos.get("grant_type", "")
    client_id, client_secret = campos.get("client_id", ""), campos.get("client_secret", "")

    if authorization and authorization.lower().startswith("basic "):
        try:
            decodificado = base64.b64decode(authorization[6:].strip(), validate=True).decode("utf-8")
            usuario, _, senha = decodificado.partition(":")
            client_id, client_secret = unquote_plus(usuario), unquote_plus(senha)
        except (binascii.Error, UnicodeDecodeError):
            raise ErroOAuth(401, "invalid_client", "Cabeçalho Basic inválido.")

    return grant_type, client_id, client_secret, campos.get("scope")


def escopos_concedidos(permitidos: list[str], pedido: str | None) -> list[str]:
    """Sem scope no pedido: todos os escopos do cliente. Com scope: só os pedidos, se ele tiver."""
    if not pedido or not pedido.strip():
        return sorted(permitidos)
    pedidos = sorted(set(pedido.split()))
    negados = [e for e in pedidos if e not in permitidos]
    if negados:
        raise ErroOAuth(400, "invalid_scope", f"Escopo não permitido para este cliente: {' '.join(negados)}.")
    return pedidos


def emitir_token(conn: Connection, grant_type: str, client_id: str, client_secret: str,
                 escopo_pedido: str | None) -> dict:
    if grant_type != "client_credentials":
        raise ErroOAuth(400, "unsupported_grant_type", "Use grant_type=client_credentials.")
    if not client_id or not client_secret:
        raise ErroOAuth(401, "invalid_client", "Informe client_id e client_secret.")

    cliente = conn.execute(
        """SELECT id, clie_sigla, clie_secret_hash, clie_escopos, clie_sta_ativo
             FROM sirf.api_clientes WHERE clie_client_id = %s""",
        (client_id,),
    ).fetchone()
    # Mesmo sem cliente, confere um hash falso: a resposta leva o mesmo tempo
    secret_ok = seguranca.conferir_senha(client_secret, cliente["clie_secret_hash"] if cliente else seguranca.HASH_FALSO)
    if not cliente or not secret_ok or cliente["clie_sta_ativo"] != "S":
        log.warning("Pedido de token recusado para client_id=%s", client_id[:12])
        raise ErroOAuth(401, "invalid_client", "Cliente não encontrado, inativo ou secret incorreto.")

    escopos = escopos_concedidos(list(cliente["clie_escopos"] or []), escopo_pedido)
    token = seguranca.novo_token()
    validade = config.OAUTH_VALIDADE_SEGUNDOS
    expira = datetime.now(timezone.utc) + timedelta(seconds=validade)

    conn.execute(
        """INSERT INTO sirf.api_tokens (toke_hash, clie_id, toke_escopos, toke_dat_expiracao)
           VALUES (%s, %s, %s, %s)""",
        (seguranca.hash_token(token), cliente["id"], escopos, expira),
    )
    conn.execute("UPDATE sirf.api_clientes SET clie_dat_ultimo_token = now() WHERE id = %s", (cliente["id"],))
    # Faxina: tokens vencidos há mais de 1 dia
    conn.execute("DELETE FROM sirf.api_tokens WHERE toke_dat_expiracao < now() - interval '1 day'")

    log.info("Token emitido para %s (escopos: %s)", cliente["clie_sigla"], " ".join(escopos))
    return {"access_token": token, "token_type": "bearer", "expires_in": validade, "scope": " ".join(escopos)}


# ----------------------------------------------------------------------------
# Validação do Bearer nas rotas protegidas
# ----------------------------------------------------------------------------
def cliente_do_token(conn: Connection, token: str) -> dict | None:
    """Cliente dono do token, se o token existir, não tiver vencido e o cliente estiver ativo."""
    return conn.execute(
        """SELECT c.clie_sigla AS sigla, c.clie_nome AS nome, t.toke_escopos AS escopos
             FROM sirf.api_tokens t
             JOIN sirf.api_clientes c ON c.id = t.clie_id
            WHERE t.toke_hash = %s
              AND t.toke_dat_expiracao > now()
              AND c.clie_sta_ativo = 'S'""",
        (seguranca.hash_token(token),),
    ).fetchone()


def conferir_escopos(cliente: dict, exigidos: list[str]) -> None:
    faltando = [e for e in exigidos if e not in (cliente.get("escopos") or [])]
    if faltando:
        raise ErroOAuth(403, "insufficient_scope", f"O token não tem o escopo: {' '.join(faltando)}.")


# ----------------------------------------------------------------------------
# Cadastro de clientes (usado pelo comando python -m app.api_clientes)
# ----------------------------------------------------------------------------
def _validar_escopos(escopos: list[str]) -> list[str]:
    desconhecidos = [e for e in escopos if e not in ESCOPOS]
    if desconhecidos:
        raise ValueError(f"Escopo desconhecido: {', '.join(desconhecidos)}. Use: {', '.join(ESCOPOS)}")
    return sorted(set(escopos))


def criar_cliente(conn: Connection, sigla: str, nome: str, escopos: list[str]) -> tuple[str, str]:
    """Devolve (client_id, client_secret). O secret só aparece aqui, uma única vez."""
    client_id = secrets.token_urlsafe(16)
    client_secret = secrets.token_urlsafe(32)
    conn.execute(
        """INSERT INTO sirf.api_clientes (clie_sigla, clie_nome, clie_client_id, clie_secret_hash, clie_escopos)
           VALUES (%s, %s, %s, %s, %s)""",
        (sigla.upper(), nome, client_id, seguranca.gerar_hash_senha(client_secret), _validar_escopos(escopos)),
    )
    return client_id, client_secret


def trocar_secret(conn: Connection, sigla: str) -> tuple[str, str] | None:
    """Gera um secret novo (o antigo para de funcionar) e derruba os tokens em uso."""
    client_secret = secrets.token_urlsafe(32)
    linha = conn.execute(
        """UPDATE sirf.api_clientes SET clie_secret_hash = %s WHERE clie_sigla = %s
           RETURNING id, clie_client_id""",
        (seguranca.gerar_hash_senha(client_secret), sigla.upper()),
    ).fetchone()
    if not linha:
        return None
    conn.execute("DELETE FROM sirf.api_tokens WHERE clie_id = %s", (linha["id"],))
    return linha["clie_client_id"], client_secret


def alterar_situacao(conn: Connection, sigla: str, ativo: bool) -> bool:
    linha = conn.execute(
        "UPDATE sirf.api_clientes SET clie_sta_ativo = %s WHERE clie_sigla = %s RETURNING id",
        ("S" if ativo else "N", sigla.upper()),
    ).fetchone()
    if linha and not ativo:
        conn.execute("DELETE FROM sirf.api_tokens WHERE clie_id = %s", (linha["id"],))
    return linha is not None


def alterar_escopos(conn: Connection, sigla: str, escopos: list[str]) -> bool:
    linha = conn.execute(
        "UPDATE sirf.api_clientes SET clie_escopos = %s WHERE clie_sigla = %s RETURNING id",
        (_validar_escopos(escopos), sigla.upper()),
    ).fetchone()
    return linha is not None


def listar_clientes(conn: Connection) -> list[dict]:
    return conn.execute(
        """SELECT clie_sigla AS sigla, clie_nome AS nome, clie_client_id AS client_id,
                  array_to_string(clie_escopos, ' ') AS escopos, clie_sta_ativo AS ativo,
                  clie_dat_ultimo_token AS ultimo_token
             FROM sirf.api_clientes ORDER BY clie_sigla"""
    ).fetchall()
