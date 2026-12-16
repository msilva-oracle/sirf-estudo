"""Testes do assistente sem rede e sem banco: o OpenRouter e as ferramentas são simulados."""

import json

import pytest

from app import assistente, config


def _ferramentas_falsas(chamadas):
    def resumo_cadastro():
        chamadas.append(("resumo_cadastro", {}))
        return {"total": 10, "fisicas": 7, "juridicas": 3}

    def buscar_pessoas(nome="", documento="", tipo="", somente_cnpj_alfanumerico=False, limite=10):
        chamadas.append(("buscar_pessoas", {"nome": nome, "tipo": tipo}))
        return {"total_encontrado": 1, "mostrando": 1, "pessoas": [{"codigo": 1, "nome": "MARIA SILVA"}]}

    return [resumo_cadastro, buscar_pessoas]


def _resposta_ferramenta(nome, argumentos):
    return {"choices": [{"message": {"content": None, "tool_calls": [
        {"id": "c1", "type": "function", "function": {"name": nome, "arguments": json.dumps(argumentos)}}]}}]}


def _resposta_texto(texto):
    return {"choices": [{"message": {"content": texto}}]}


PERGUNTA = [{"papel": "usuario", "texto": "Quantas pessoas temos?"}]


def test_openrouter_chama_ferramenta_e_responde(monkeypatch):
    respostas = iter([_resposta_ferramenta("resumo_cadastro", {}), _resposta_texto("Temos 10 pessoas.")])
    enviados = []
    monkeypatch.setattr(assistente, "_post_openrouter", lambda p: enviados.append(p) or next(respostas))
    chamadas = []

    resultado = assistente._responder([("openrouter", "teste/modelo")], _ferramentas_falsas(chamadas), PERGUNTA)

    assert resultado == {"resposta": "Temos 10 pessoas.", "modelo": "openrouter:teste/modelo"}
    assert chamadas == [("resumo_cadastro", {})]
    # na 2a ida, o resultado da ferramenta voltou para o modelo
    ultima = enviados[1]["messages"][-1]
    assert ultima["role"] == "tool" and json.loads(ultima["content"])["total"] == 10


def test_ferramenta_inexistente_ou_parametro_errado_vira_erro_para_o_modelo():
    chamadas = []
    por_nome = {f.__name__: f for f in _ferramentas_falsas(chamadas)}
    assert "erro" in assistente._executar_ferramenta(por_nome, "apagar_tudo", "{}")
    assert "erro" in assistente._executar_ferramenta(por_nome, "buscar_pessoas", '{"cidade": "X"}')
    assert "erro" in assistente._executar_ferramenta(por_nome, "buscar_pessoas", "nao e json")
    assert chamadas == []


def test_troca_para_o_proximo_modelo_quando_um_falha(monkeypatch):
    def falha(modelo, ferramentas, mensagens, instrucoes=None):
        raise assistente._ErroProvedor("cota esgotada", 429)

    monkeypatch.setattr(assistente, "_gemini", falha)
    monkeypatch.setattr(assistente, "_post_openrouter", lambda p: _resposta_texto("Oi!"))

    resultado = assistente._responder([("gemini", "g1"), ("openrouter", "o1")], [], PERGUNTA)
    assert resultado["modelo"] == "openrouter:o1"


def test_erro_amigavel_quando_todos_falham(monkeypatch):
    monkeypatch.setattr(assistente, "_post_openrouter", lambda p: {"error": {"code": 402, "message": "sem crédito"}})
    with pytest.raises(assistente.ErroAssistente):
        assistente._responder([("openrouter", "o1"), ("openrouter", "o2")], [], PERGUNTA)


def test_para_se_o_modelo_ficar_chamando_ferramenta_sem_parar(monkeypatch):
    monkeypatch.setattr(assistente, "_post_openrouter", lambda p: _resposta_ferramenta("resumo_cadastro", {}))
    with pytest.raises(assistente.ErroAssistente):
        assistente._responder([("openrouter", "o1")], _ferramentas_falsas([]), PERGUNTA)


def test_lista_de_modelos(monkeypatch):
    monkeypatch.setenv("IA_MODELOS", "openrouter:qwen/qwen3:free, gemini:gemini-3.5-flash")
    assert config._lista_ia() == [("openrouter", "qwen/qwen3:free"), ("gemini", "gemini-3.5-flash")]

    monkeypatch.setattr(config, "IA_MODELOS", config._lista_ia())
    monkeypatch.setattr(config, "GEMINI_API_KEY", "")
    monkeypatch.setattr(config, "OPENROUTER_API_KEY", "x")
    assert assistente._modelos_disponiveis() == [("openrouter", "qwen/qwen3:free")]   # gemini sem chave é pulado
