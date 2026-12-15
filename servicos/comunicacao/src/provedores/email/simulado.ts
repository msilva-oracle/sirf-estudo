// Provedor de mentira para desenvolver sem gastar cota: só mostra a mensagem no console.

import type { Mensagem, Provedor, ResultadoEnvio } from "../../tipos.js";

export class EmailSimulado implements Provedor {
  readonly nome = "simulado";
  readonly canal = "EMAIL" as const;

  async enviar(mensagem: Mensagem): Promise<ResultadoEnvio> {
    console.log(
      [
        "----- E-MAIL SIMULADO -----",
        `Para:    ${mensagem.destino}`,
        `Assunto: ${mensagem.assunto ?? ""}`,
        "",
        mensagem.corpo,
        "---------------------------",
      ].join("\n"),
    );
    return { idExterno: `simulado-${mensagem.id}` };
  }
}
