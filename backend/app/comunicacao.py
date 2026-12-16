"""Ligação da API Python com a central de comunicação (serviço Node).

A API só põe mensagens na fila (sirf.fn_com_enfileirar); quem envia é o serviço Node.
Depois de enfileirar, a API "cutuca" o serviço (POST /processar): no Render gratuito ele dorme
sem acesso, e a chamada o acorda para enviar na hora.
"""

import logging
import threading

from . import config

log = logging.getLogger("sirf.comunicacao")


def acordar() -> None:
    """Avisa o serviço Node que há mensagem na fila, sem fazer quem chamou esperar."""
    if not config.COMUNICACAO_URL:
        return

    def chamar():
        import httpx
        try:
            httpx.post(f"{config.COMUNICACAO_URL}/processar", timeout=90,
                       headers={"X-Comunicacao-Chave": config.COMUNICACAO_CHAVE})
        except httpx.HTTPError as erro:
            log.warning("Não consegui acordar a central de comunicação: %s", erro)

    threading.Thread(target=chamar, daemon=True).start()
