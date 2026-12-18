"""Cliente do serviço de relatórios: chave no cabeçalho, parâmetros e queda para o PDF da API."""

import threading
import time
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

import pytest

from app.atendimento import jasper

PEDIDOS = []


class _Fake(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        PEDIDOS.append((self.path, self.headers.get("X-Chave-Relatorios")))
        cuni = parse_qs(urlparse(self.path).query).get("P_CUNI_ID", [""])[0]
        if cuni == "500":
            self.send_response(500)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"mensagem":"falhou"}')
        elif cuni == "lento":
            time.sleep(2)
        elif cuni == "html":
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(b"<html></html>")
        else:
            self.send_response(200)
            self.send_header("Content-Type", "application/pdf")
            self.end_headers()
            self.wfile.write(b"%PDF-1.4 teste")


@pytest.fixture
def servico(monkeypatch):
    http = ThreadingHTTPServer(("127.0.0.1", 0), _Fake)
    threading.Thread(target=http.serve_forever, daemon=True).start()
    monkeypatch.setenv("RELATORIOS_URL", f"http://127.0.0.1:{http.server_port}/")
    monkeypatch.setenv("RELATORIOS_CHAVE", "segredo-de-teste-123")
    monkeypatch.setenv("RELATORIOS_TIMEOUT", "1")
    monkeypatch.setenv("NO_PROXY", "127.0.0.1")
    PEDIDOS.clear()
    yield
    http.shutdown()


def test_sem_configuracao_nao_chama(monkeypatch):
    monkeypatch.delenv("RELATORIOS_URL", raising=False)
    assert jasper.configurado() is False
    assert jasper.extrato(1, date(2026, 12, 18), "ADMIN", None) is None


def test_extrato_manda_chave_e_parametros(servico):
    pdf = jasper.extrato(123, date(2026, 12, 18), "ADMIN", [10, 11])
    assert pdf.startswith(b"%PDF")
    caminho, chave = PEDIDOS[0]
    assert chave == "segredo-de-teste-123"
    assert caminho.startswith("/relatorios/RF0022103.pdf?")
    params = parse_qs(urlparse(caminho).query)
    assert params["P_CUNI_ID"] == ["123"]
    assert params["P_DATA"] == ["18/12/2026"]
    assert params["P_PARCELAS"] == ["10,11"]


def test_sem_parcelas_nao_manda_o_parametro(servico):
    jasper.extrato(123, date(2026, 12, 18), "ADMIN", None)
    assert "P_PARCELAS" not in parse_qs(urlparse(PEDIDOS[0][0]).query)


@pytest.mark.parametrize("cuni", ["500", "lento", "html"])
def test_falha_do_servico_devolve_none(servico, cuni):
    assert jasper.gerar("RF0022103", {"P_CUNI_ID": cuni}) is None
