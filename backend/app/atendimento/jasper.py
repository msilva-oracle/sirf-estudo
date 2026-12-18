"""Cliente do serviço de relatórios JasperReports (servicos/relatorios).

O serviço Java preenche o .jrxml direto no banco e devolve o PDF. A API continua
dona do login: só ela conhece a chave (RELATORIOS_CHAVE) e chama o serviço.

Configuração (variáveis de ambiente da API):
  RELATORIOS_URL      ex.: https://sirf-relatorios.onrender.com  (vazio = não usa o Jasper)
  RELATORIOS_CHAVE    o mesmo segredo configurado no serviço
  RELATORIOS_TIMEOUT  segundos (padrão 75: no plano gratuito o serviço "acorda" devagar)

Se o serviço não estiver configurado ou falhar, quem chamou usa o PDF próprio da API.
"""

import logging
import os
import urllib.error
import urllib.parse
import urllib.request
from datetime import date

log = logging.getLogger(__name__)


def configurado() -> bool:
    return bool(os.environ.get("RELATORIOS_URL") and os.environ.get("RELATORIOS_CHAVE"))


def gerar(relatorio: str, parametros: dict) -> bytes | None:
    """Pede o relatório ao serviço. Devolve o PDF, ou None se não deu (o motivo vai para o log)."""
    if not configurado():
        return None
    consulta = urllib.parse.urlencode({k: v for k, v in parametros.items() if v not in (None, "")})
    url = f"{os.environ['RELATORIOS_URL'].rstrip('/')}/relatorios/{relatorio}.pdf?{consulta}"
    pedido = urllib.request.Request(url, headers={"X-Chave-Relatorios": os.environ["RELATORIOS_CHAVE"]})
    try:
        with urllib.request.urlopen(pedido, timeout=float(os.environ.get("RELATORIOS_TIMEOUT", "75"))) as resposta:
            conteudo = resposta.read()
            if resposta.headers.get_content_type() != "application/pdf" or not conteudo.startswith(b"%PDF"):
                log.warning("Serviço de relatórios devolveu algo que não é PDF (%s).", relatorio)
                return None
            return conteudo
    except urllib.error.HTTPError as e:
        log.warning("Serviço de relatórios respondeu %s para %s: %s", e.code, relatorio, e.read()[:300])
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        log.warning("Serviço de relatórios fora do ar (%s): %s", relatorio, e)
    return None


def extrato(cuni_id: int, data_base: date, usuario: str, parcelas: list[int] | None) -> bytes | None:
    """RF0022103 - extrato de débitos."""
    return gerar("RF0022103", {
        "P_CUNI_ID": cuni_id,
        "P_DATA": f"{data_base:%d/%m/%Y}",
        "P_USUARIO": usuario,
        "P_LGPD": "N",
        "P_PARCELAS": ",".join(str(i) for i in parcelas) if parcelas else None,
    })
