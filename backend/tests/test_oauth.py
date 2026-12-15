"""Testes do OAuth2 e da API de integração, sem banco (conexão simulada)."""

import base64

import pytest
from fastapi.testclient import TestClient

from app import oauth, seguranca
from app.banco import conexao
from app.main import app

SECRET = "segredo-de-teste-123"
HASH_SECRET = seguranca.gerar_hash_senha(SECRET)
INDICADORES = {"total": 10, "fisicas": 7, "juridicas": 3, "ativas": 9, "inativas": 1,
               "cnpj_alfanumerico": 2, "servidores": 1}


class _Cursor:
    def __init__(self, valor):
        self.valor = valor

    def fetchone(self):
        return self.valor

    def fetchall(self):
        return self.valor or []


class ConexaoFalsa:
    """Responde conforme um trecho do SQL. Guarda tudo o que foi executado."""

    def __init__(self, cliente=None, dono_token=None):
        self.respostas = {
            "WHERE clie_client_id": cliente,
            "FROM sirf.api_tokens t": dono_token,
            "fn_indicadores_pessoas": INDICADORES,
        }
        self.executados = []

    def execute(self, sql, params=None):
        self.executados.append((sql, params))
        for trecho, valor in self.respostas.items():
            if trecho in sql:
                return _Cursor(valor)
        return _Cursor(None)


def _cliente(ativo="S", escopos=("indicadores:ler",)):
    return {"id": 1, "clie_sigla": "NFE", "clie_secret_hash": HASH_SECRET,
            "clie_escopos": list(escopos), "clie_sta_ativo": ativo}


@pytest.fixture
def api():
    def usar(conn):
        app.dependency_overrides[conexao] = lambda: conn
        return TestClient(app)
    yield usar
    app.dependency_overrides.clear()


def _basic(usuario, senha):
    return "Basic " + base64.b64encode(f"{usuario}:{senha}".encode()).decode()


# ----------------------------------------------------------------------------
# /oauth/token
# ----------------------------------------------------------------------------
def test_token_com_basic_igual_ao_ords(api):
    conn = ConexaoFalsa(cliente=_cliente())
    r = api(conn).post("/oauth/token", data={"grant_type": "client_credentials"},
                       headers={"Authorization": _basic("abc", SECRET)})
    assert r.status_code == 200
    corpo = r.json()
    assert corpo["token_type"] == "bearer" and corpo["expires_in"] == 3600
    assert corpo["scope"] == "indicadores:ler" and len(corpo["access_token"]) > 30
    assert r.headers["cache-control"] == "no-store"
    # o banco recebe só o hash do token, nunca o token
    insert = next(p for s, p in conn.executados if "INSERT INTO sirf.api_tokens" in s)
    assert insert[0] == seguranca.hash_token(corpo["access_token"])


def test_token_com_credenciais_no_corpo(api):
    r = api(ConexaoFalsa(cliente=_cliente())).post("/oauth/token", data={
        "grant_type": "client_credentials", "client_id": "abc", "client_secret": SECRET})
    assert r.status_code == 200


@pytest.mark.parametrize("cliente, secret", [(None, SECRET), (_cliente(), "errado"), (_cliente(ativo="N"), SECRET)])
def test_token_recusado(api, cliente, secret):
    r = api(ConexaoFalsa(cliente=cliente)).post("/oauth/token", data={"grant_type": "client_credentials"},
                                                headers={"Authorization": _basic("abc", secret)})
    assert r.status_code == 401
    assert r.json()["error"] == "invalid_client"


def test_grant_type_errado(api):
    r = api(ConexaoFalsa()).post("/oauth/token", data={"grant_type": "password"})
    assert r.status_code == 400 and r.json()["error"] == "unsupported_grant_type"


def test_escopo_pedido():
    assert oauth.escopos_concedidos(["a", "b"], None) == ["a", "b"]
    assert oauth.escopos_concedidos(["a", "b"], "b") == ["b"]
    with pytest.raises(oauth.ErroOAuth) as erro:
        oauth.escopos_concedidos(["a"], "a c")
    assert erro.value.erro == "invalid_scope"


# ----------------------------------------------------------------------------
# Rotas protegidas
# ----------------------------------------------------------------------------
def test_sem_token(api):
    r = api(ConexaoFalsa()).get("/api/v1/indicadores/pessoas")
    assert r.status_code == 401
    assert r.json()["error"] == "invalid_token"
    assert r.headers["www-authenticate"].startswith("Bearer")


def test_token_vencido_ou_inexistente(api):
    r = api(ConexaoFalsa(dono_token=None)).get("/api/v1/indicadores/pessoas",
                                               headers={"Authorization": "Bearer xyz"})
    assert r.status_code == 401


def test_token_sem_o_escopo(api):
    dono = {"sigla": "NFE", "nome": "Sistema NFS-e", "escopos": ["assistente:perguntar"]}
    r = api(ConexaoFalsa(dono_token=dono)).get("/api/v1/indicadores/pessoas",
                                               headers={"Authorization": "Bearer xyz"})
    assert r.status_code == 403 and r.json()["error"] == "insufficient_scope"


def test_indicadores_com_token_valido(api):
    dono = {"sigla": "NFE", "nome": "Sistema NFS-e", "escopos": ["indicadores:ler"]}
    r = api(ConexaoFalsa(dono_token=dono)).get("/api/v1/indicadores/pessoas",
                                               headers={"Authorization": "Bearer xyz"})
    assert r.status_code == 200 and r.json() == INDICADORES


def test_swagger_mostra_o_oauth2():
    esquemas = TestClient(app).get("/openapi.json").json()["components"]["securitySchemes"]
    fluxo = esquemas["OAuth2 (client credentials)"]["flows"]["clientCredentials"]
    assert fluxo["tokenUrl"] == "/oauth/token" and "indicadores:ler" in fluxo["scopes"]


# ----------------------------------------------------------------------------
# Central de comunicação (só a entrada na fila; o envio é do serviço Node)
# ----------------------------------------------------------------------------
def test_notificacao_entra_na_fila(api):
    from datetime import datetime, timezone
    dono = {"sigla": "NFE", "nome": "Sistema NFS-e", "escopos": ["notificacoes:enviar"]}
    conn = ConexaoFalsa(dono_token=dono)
    conn.respostas["fn_com_enfileirar"] = {"id": 5}
    conn.respostas["FROM sirf.com_notificacoes"] = {
        "id": 5, "canal": "EMAIL", "destino": "a@b.com", "modelo": "TESTE", "situacao": "PENDENTE",
        "tentativas": 0, "erro": None, "data_inclusao": datetime.now(timezone.utc), "data_envio": None}
    r = api(conn).post("/api/v1/notificacoes", headers={"Authorization": "Bearer xyz"},
                       json={"canal": "EMAIL", "destino": "a@b.com", "modelo": "TESTE", "variaveis": {"nome": "Ana"}})
    assert r.status_code == 202 and r.json()["situacao"] == "PENDENTE"
    sql, params = next((s, p) for s, p in conn.executados if "fn_com_enfileirar" in s)
    assert params[0] == "EMAIL" and params[4] == "NFE"   # origem = cliente do token


def test_notificacao_exige_escopo(api):
    dono = {"sigla": "NFE", "nome": "Sistema NFS-e", "escopos": ["indicadores:ler"]}
    r = api(ConexaoFalsa(dono_token=dono)).post("/api/v1/notificacoes", headers={"Authorization": "Bearer xyz"},
                                                json={"canal": "EMAIL", "destino": "a@b.com", "modelo": "TESTE"})
    assert r.status_code == 403
