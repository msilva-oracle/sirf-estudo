// Envio de e-mail transacional pela API do Brevo.
// Documentação: https://developers.brevo.com/reference/sendtransacemail

import { ErroProvedor, type Mensagem, type Provedor, type ResultadoEnvio } from "../../tipos.js";

const URL_BREVO = "https://api.brevo.com/v3/smtp/email";

export interface OpcoesBrevo {
  apiKey: string;
  remetenteEmail: string;
  remetenteNome: string;
  /** Permite trocar o fetch nos testes. */
  fetch?: typeof fetch;
}

export class EmailBrevo implements Provedor {
  readonly nome = "brevo";
  readonly canal = "EMAIL" as const;
  private readonly fetch: typeof fetch;

  constructor(private readonly opcoes: OpcoesBrevo) {
    if (!opcoes.apiKey) throw new Error("Falta BREVO_API_KEY.");
    if (!opcoes.remetenteEmail) throw new Error("Falta BREVO_REMETENTE_EMAIL (o remetente confirmado no Brevo).");
    this.fetch = opcoes.fetch ?? fetch;
  }

  async enviar(mensagem: Mensagem): Promise<ResultadoEnvio> {
    let resposta: Response;
    try {
      resposta = await this.fetch(URL_BREVO, {
        method: "POST",
        headers: {
          "api-key": this.opcoes.apiKey,
          "content-type": "application/json",
          accept: "application/json",
        },
        body: JSON.stringify({
          sender: { email: this.opcoes.remetenteEmail, name: this.opcoes.remetenteNome },
          to: [{ email: mensagem.destino }],
          subject: mensagem.assunto ?? "SIRF",
          // Só texto puro: nada do que veio nas variáveis vira HTML (evita injeção de conteúdo)
          textContent: mensagem.corpo,
          headers: { "X-SIRF-Notificacao": String(mensagem.id) },
        }),
        signal: AbortSignal.timeout(20_000),
      });
    } catch (erro) {
      // Sem rede, DNS, timeout: passageiro, a fila tenta de novo
      throw new ErroProvedor(`Falha de rede ao chamar o Brevo: ${(erro as Error).message}`, false);
    }

    const corpo = await resposta.text();
    if (resposta.ok) {
      const dados = corpo ? (JSON.parse(corpo) as { messageId?: string }) : {};
      return { idExterno: dados.messageId };
    }

    // 429 (limite) e 5xx (Brevo instável): tentar de novo mais tarde.
    // Demais 4xx (e-mail inválido, chave errada, remetente não confirmado): não adianta repetir.
    const passageiro = resposta.status === 429 || resposta.status >= 500;
    throw new ErroProvedor(`Brevo respondeu ${resposta.status}: ${corpo.slice(0, 500)}`, !passageiro);
  }
}
