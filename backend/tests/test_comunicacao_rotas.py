"""Testes das telas de e-mail e SMS (sem banco)."""

import pytest
from fastapi.testclient import TestClient

from app import comunicacao
from app.banco import conexao
from app.dependencias import usuario_logado
from app.main import app


class _Cursor:
    def __init__(self, valor):
        self.valor = valor

    def fetchone(self):
        return self.valor

    def fetchall(self):
        return self.valor or []


class ConexaoFalsa:
    def __init__(self):
        self.executados = []

    def execute(self, sql, params=None):
        self.executados.append((sql, params))
        return _Cursor({"id": 11} if "fn_com_enfileirar" in sql else [])


@pytest.fixture
def api(monkeypatch):
    monkeypatch.setattr(comunicacao, "acordar", lambda: None)
    conn = ConexaoFalsa()
    app.dependency_overrides[conexao] = lambda: conn
    app.dependency_overrides[usuario_logado] = lambda: {"id": 1, "usua_login": "ADMIN"}
    yield TestClient(app), conn
    app.dependency_overrides.clear()


def _parametros(conn):
    return next(p for s, p in conn.executados if "fn_com_enfileirar" in s)


def test_email_livre_leva_assunto_e_texto(api):
    cliente, conn = api
    r = cliente.post("/api/comunicacao/enviar", json={"canal": "EMAIL", "destino": "a@b.com",
                                                      "assunto": "Aviso", "texto": "Olá"})
    assert r.status_code == 202
    canal, destino, modelo, variaveis, origem = _parametros(conn)
    assert (canal, modelo, origem) == ("EMAIL", "LIVRE", "SIRF:ADMIN")
    assert variaveis.obj == {"texto": "Olá", "assunto": "Aviso"}


def test_sms_por_modelo(api):
    cliente, conn = api
    r = cliente.post("/api/comunicacao/enviar", json={"canal": "SMS", "destino": "11958970560",
                                                      "modelo": "aviso_vencimento",
                                                      "variaveis": {"valor": "10,00", "vencimento": "20/12"}})
    assert r.status_code == 202
    assert _parametros(conn)[2] == "AVISO_VENCIMENTO"


@pytest.mark.parametrize("corpo", [
    {"canal": "EMAIL", "destino": "a@b.com", "texto": "sem assunto"},
    {"canal": "SMS", "destino": "11958970560"},
    {"canal": "WHATSAPP", "destino": "11958970560", "texto": "x"},
])
def test_pedidos_invalidos(api, corpo):
    cliente, _ = api
    assert cliente.post("/api/comunicacao/enviar", json=corpo).status_code == 422
