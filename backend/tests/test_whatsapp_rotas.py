"""Testes da tela de conversas do WhatsApp, sem banco (conexão simulada)."""

from datetime import datetime, timezone

import pytest
from fastapi.testclient import TestClient

from app import comunicacao
from app.banco import conexao
from app.dependencias import usuario_logado
from app.main import app

AGORA = datetime.now(timezone.utc)


class _Cursor:
    def __init__(self, valor):
        self.valor = valor

    def fetchone(self):
        return self.valor[0] if isinstance(self.valor, list) else self.valor

    def fetchall(self):
        return self.valor if isinstance(self.valor, list) else ([self.valor] if self.valor else [])


class ConexaoFalsa:
    def __init__(self, respostas):
        self.respostas = respostas
        self.executados = []

    def execute(self, sql, params=None):
        self.executados.append((sql, params))
        for trecho, valor in self.respostas.items():
            if trecho in sql:
                return _Cursor(valor)
        return _Cursor(None)


@pytest.fixture
def cliente(monkeypatch):
    monkeypatch.setattr(comunicacao, "acordar", lambda: None)

    def usar(conn):
        app.dependency_overrides[conexao] = lambda: conn
        app.dependency_overrides[usuario_logado] = lambda: {"id": 1, "usua_login": "ADMIN", "usua_nome": "Admin"}
        return TestClient(app)
    yield usar
    app.dependency_overrides.clear()


def test_envio_de_texto_usa_o_modelo_livre_e_marca_respondidas(cliente):
    conn = ConexaoFalsa({"fn_com_enfileirar": {"id": 7}})
    r = cliente(conn).post("/api/whatsapp/enviar", json={"telefone": "(11) 95897-0560", "texto": "Olá!"})
    assert r.status_code == 202 and r.json()["id"] == 7
    sql, params = next((s, p) for s, p in conn.executados if "fn_com_enfileirar" in s)
    assert params[1] == "LIVRE" and params[3] == "SIRF:ADMIN"
    assert any("fn_com_marcar_respondidas" in s and p == ("5511958970560",) for s, p in conn.executados)


def test_envio_de_template_nao_marca_respondidas(cliente):
    conn = ConexaoFalsa({"fn_com_enfileirar": {"id": 8}})
    r = cliente(conn).post("/api/whatsapp/enviar", json={"telefone": "11958970560", "modelo": "hello_world"})
    assert r.status_code == 202
    sql, params = next((s, p) for s, p in conn.executados if "fn_com_enfileirar" in s)
    assert params[1] == "HELLO_WORLD"
    assert not any("fn_com_marcar_respondidas" in s for s, _ in conn.executados)


@pytest.mark.parametrize("corpo", [{"telefone": "11958970560"}, {"telefone": "11958970560", "texto": "oi", "modelo": "X"}])
def test_exige_texto_ou_modelo(cliente, corpo):
    assert cliente(ConexaoFalsa({})).post("/api/whatsapp/enviar", json=corpo).status_code == 422


def test_conversa_normaliza_telefone_e_traz_mensagens(cliente):
    msg = {"direcao": "RECEBIDA", "id": 1, "texto": "oi sirf", "modelo": None, "data": AGORA,
           "situacao": "NOVA", "entrega": None, "erro": None, "origem": None}
    conn = ConexaoFalsa({
        "FROM sirf.vw_com_whatsapp_conversas WHERE telefone": {"nome": "Marcio", "janela_aberta": True, "janela_ate": AGORA},
        "FROM sirf.vw_com_whatsapp_mensagens": [msg],
    })
    r = cliente(conn).get("/api/whatsapp/conversas/11958970560")
    assert r.status_code == 200
    corpo = r.json()
    assert corpo["telefone"] == "5511958970560" and corpo["janela_aberta"] is True
    assert corpo["mensagens"][0]["texto"] == "oi sirf"
