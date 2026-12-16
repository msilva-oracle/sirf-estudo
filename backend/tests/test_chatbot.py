"""Testes do chatbot do WhatsApp (sem banco e sem IA)."""

import pytest
from fastapi.testclient import TestClient

from app import chatbot, config
from app.main import app


@pytest.mark.parametrize("resposta, encaminhar, texto", [
    ("Olá! Temos 2004 pessoas no cadastro.", False, "Olá! Temos 2004 pessoas no cadastro."),
    ("[ATENDENTE] Um atendente vai falar com você.", True, "Um atendente vai falar com você."),
    ("[ATENDENTE]", True, chatbot.AVISO_PADRAO),
    ("", True, chatbot.AVISO_PADRAO),
])
def test_interpretar_resposta_do_assistente(resposta, encaminhar, texto):
    assert chatbot.interpretar(resposta) == (encaminhar, texto)


def test_perfil_publico_nao_tem_busca_de_pessoas():
    from app import assistente
    instrucoes, ferramentas = assistente.PERFIS["publico"]
    assert ferramentas == ("resumo_cadastro",)
    assert "[ATENDENTE]" in instrucoes


def test_endpoint_interno_exige_a_chave(monkeypatch):
    chamados = []
    monkeypatch.setattr(config, "COMUNICACAO_CHAVE", "chave-certa")
    monkeypatch.setattr(chatbot, "processar", lambda i: chamados.append(i))
    cliente = TestClient(app)
    assert cliente.post("/api/interno/whatsapp/chatbot/5").status_code == 401
    assert cliente.post("/api/interno/whatsapp/chatbot/5", headers={"X-Comunicacao-Chave": "errada"}).status_code == 401
    r = cliente.post("/api/interno/whatsapp/chatbot/5", headers={"X-Comunicacao-Chave": "chave-certa"})
    assert r.status_code == 202 and chamados == [5]


def test_chatbot_desligado_nao_faz_nada(monkeypatch):
    monkeypatch.setattr(config, "CHATBOT_WHATSAPP", False)
    assert chatbot.processar(1) == "DESLIGADO"
