// Envio de SMS pela API da Vonage (antiga Nexmo).
// Porte da PKG_SMS.PRC_ENVIAR_SMS do Oracle: mesmo endpoint, mesmo corpo e mesma leitura da resposta.
// Documentação: https://developer.vonage.com/en/api/sms

import { ErroProvedor, type Mensagem, type Provedor, type ResultadoEnvio } from "../../tipos.js";

const URL_VONAGE = "https://rest.nexmo.com/sms/json";

// Status da Vonage que valem nova tentativa: 1 = limite por segundo, 5 = erro interno deles.
// Os demais (credencial, número inválido, saldo, número fora da lista de teste...) são definitivos.
const STATUS_PASSAGEIROS = new Set(["1", "5"]);

export interface OpcoesVonage {
  apiKey: string;
  apiSecret: string;
  remetente: string;
  fetch?: typeof fetch;
}

interface RespostaVonage {
  messages?: { status?: string; "message-id"?: string; "error-text"?: string }[];
}

export class SmsVonage implements Provedor {
  readonly nome = "vonage";
  readonly canal = "SMS" as const;
  private readonly fetch: typeof fetch;

  constructor(private readonly opcoes: OpcoesVonage) {
    if (!opcoes.apiKey) throw new Error("Falta VONAGE_API_KEY.");
    if (!opcoes.apiSecret) throw new Error("Falta VONAGE_API_SECRET.");
    this.fetch = opcoes.fetch ?? fetch;
  }

  async enviar(mensagem: Mensagem): Promise<ResultadoEnvio> {
    // Mesmo corpo da procedure: from, to, text em x-www-form-urlencoded.
    // O telefone já chega normalizado pelo banco (só dígitos, com 55), como na procedure.
    const corpo = new URLSearchParams({ from: this.opcoes.remetente || "SIRF", to: mensagem.destino, text: mensagem.corpo });
    // Acentos (ã, ç...) só saem certos como unicode
    if (/[^\x00-\x7F]/.test(mensagem.corpo)) corpo.set("type", "unicode");

    let resposta: Response;
    try {
      resposta = await this.fetch(URL_VONAGE, {
        method: "POST",
        headers: {
          // Basic base64(API_KEY:API_SECRET), igual à procedure
          authorization: "Basic " + Buffer.from(`${this.opcoes.apiKey}:${this.opcoes.apiSecret}`).toString("base64"),
          "content-type": "application/x-www-form-urlencoded",
          accept: "application/json",
        },
        body: corpo.toString(),
        signal: AbortSignal.timeout(20_000),
      });
    } catch (erro) {
      throw new ErroProvedor(`Falha de rede ao chamar a Vonage: ${(erro as Error).message}`, false);
    }

    const texto = await resposta.text();
    if (resposta.status === 429 || resposta.status >= 500) {
      throw new ErroProvedor(`Vonage respondeu ${resposta.status}: ${texto.slice(0, 300)}`, false);
    }
    if (!resposta.ok) {
      throw new ErroProvedor(`Vonage respondeu ${resposta.status}: ${texto.slice(0, 300)}`, true);
    }

    // A Vonage responde 200 mesmo quando recusa: o resultado está em messages[0].status
    let dados: RespostaVonage;
    try {
      dados = JSON.parse(texto) as RespostaVonage;
    } catch {
      throw new ErroProvedor(`Resposta inesperada da Vonage: ${texto.slice(0, 300)}`, false);
    }
    const primeira = dados.messages?.[0];
    const status = primeira?.status ?? "N/A";
    if (status === "0") {
      return { idExterno: primeira?.["message-id"] };
    }
    const detalhe = primeira?.["error-text"] ? ` - ${primeira["error-text"]}` : "";
    throw new ErroProvedor(`Erro Vonage. Status: ${status}${detalhe}`, !STATUS_PASSAGEIROS.has(status));
  }
}
