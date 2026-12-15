// WhatsApp de mentira para desenvolver: só mostra no console.

import type { Mensagem, Provedor, ResultadoEnvio } from "../../tipos.js";

export class WhatsappSimulado implements Provedor {
  readonly nome = "simulado";
  readonly canal = "WHATSAPP" as const;

  async enviar(mensagem: Mensagem): Promise<ResultadoEnvio> {
    const conteudo = mensagem.template
      ? `[template ${mensagem.template} / ${mensagem.idioma}] ${JSON.stringify(mensagem.parametros ?? [])}`
      : mensagem.corpo;
    console.log(`----- WHATSAPP SIMULADO -----\nPara: +${mensagem.destino}\n${conteudo}\n-----------------------------`);
    return { idExterno: `simulado-${mensagem.id}` };
  }
}
