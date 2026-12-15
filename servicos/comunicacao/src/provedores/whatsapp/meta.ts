// Envio pelo WhatsApp com a Cloud API da Meta.
// Documentação: https://developers.facebook.com/docs/whatsapp/cloud-api/reference/messages
//
// Dois jeitos de enviar:
//   * template aprovado pela Meta (ex.: hello_world): funciona a qualquer hora;
//   * texto livre: só dentro da janela de 24 h desde a última mensagem que a pessoa mandou.

import { ErroProvedor, type Mensagem, type Provedor, type ResultadoEnvio } from "../../tipos.js";

export interface OpcoesWhatsapp {
  token: string;
  phoneNumberId: string;
  versaoApi: string;
  fetch?: typeof fetch;
}

interface RespostaMeta {
  messages?: { id?: string }[];
  error?: { code?: number; error_subcode?: number; message?: string; error_data?: { details?: string } };
}

// Códigos da Meta que valem nova tentativa: limites de envio e instabilidade
const CODIGOS_PASSAGEIROS = new Set([1, 2, 4, 80007, 130429, 131000, 131016, 131048, 131056]);

// Explicação em português para os erros mais comuns no começo
const DICAS: Record<number, string> = {
  131047: "fora da janela de 24 h: a pessoa precisa mandar uma mensagem antes, ou use um template aprovado (ex.: HELLO_WORLD)",
  131030: "número não está na lista de destinatários do número de teste (painel da Meta > Gerenciar destinatários). " +
    "Celular do Brasil: confira se o número foi cadastrado com ou sem o 9 e use igual",
  190: "token inválido ou vencido: gere o token permanente do usuário do sistema",
  132001: "template não existe ou idioma errado",
};

export class WhatsappMeta implements Provedor {
  readonly nome = "meta";
  readonly canal = "WHATSAPP" as const;
  private readonly fetch: typeof fetch;

  constructor(private readonly opcoes: OpcoesWhatsapp) {
    if (!opcoes.token) throw new Error("Falta WHATSAPP_TOKEN.");
    if (!opcoes.phoneNumberId) throw new Error("Falta WHATSAPP_PHONE_NUMBER_ID.");
    this.fetch = opcoes.fetch ?? fetch;
  }

  /** Corpo da chamada: template (se o modelo for template da Meta) ou texto livre. */
  static montarCorpo(mensagem: Mensagem): Record<string, unknown> {
    const base = { messaging_product: "whatsapp", recipient_type: "individual", to: mensagem.destino };
    if (mensagem.template) {
      const parametros = mensagem.parametros ?? [];
      return {
        ...base,
        type: "template",
        template: {
          name: mensagem.template,
          language: { code: mensagem.idioma || "pt_BR" },
          ...(parametros.length > 0 && {
            components: [{ type: "body", parameters: parametros.map((text) => ({ type: "text", text })) }],
          }),
        },
      };
    }
    return { ...base, type: "text", text: { preview_url: false, body: mensagem.corpo } };
  }

  async enviar(mensagem: Mensagem): Promise<ResultadoEnvio> {
    const url = `https://graph.facebook.com/${this.opcoes.versaoApi}/${this.opcoes.phoneNumberId}/messages`;
    let resposta: Response;
    try {
      resposta = await this.fetch(url, {
        method: "POST",
        headers: { authorization: `Bearer ${this.opcoes.token}`, "content-type": "application/json" },
        body: JSON.stringify(WhatsappMeta.montarCorpo(mensagem)),
        signal: AbortSignal.timeout(20_000),
      });
    } catch (erro) {
      throw new ErroProvedor(`Falha de rede ao chamar a Meta: ${(erro as Error).message}`, false);
    }

    const texto = await resposta.text();
    let dados: RespostaMeta = {};
    try {
      dados = texto ? (JSON.parse(texto) as RespostaMeta) : {};
    } catch {
      /* resposta não é JSON: tratada abaixo pelo status */
    }

    if (resposta.ok && dados.messages?.[0]?.id) {
      return { idExterno: dados.messages[0].id };
    }

    const codigo = dados.error?.code;
    const dica = codigo !== undefined && DICAS[codigo] ? ` (${DICAS[codigo]})` : "";
    const detalhe = dados.error?.error_data?.details ?? dados.error?.message ?? texto.slice(0, 300);
    const passageiro = resposta.status >= 500 || (codigo !== undefined && CODIGOS_PASSAGEIROS.has(codigo));
    throw new ErroProvedor(`Meta respondeu ${resposta.status}, código ${codigo ?? "?"}: ${detalhe}${dica}`, !passageiro);
  }
}
