// SMS de mentira para desenvolver sem gastar crédito: só mostra no console.

import type { Mensagem, Provedor, ResultadoEnvio } from "../../tipos.js";

export class SmsSimulado implements Provedor {
  readonly nome = "simulado";
  readonly canal = "SMS" as const;

  async enviar(mensagem: Mensagem): Promise<ResultadoEnvio> {
    console.log(`----- SMS SIMULADO -----\nPara: +${mensagem.destino}\n${mensagem.corpo}\n------------------------`);
    return { idExterno: `simulado-${mensagem.id}` };
  }
}
