// Webhook do WhatsApp: a Meta chama este serviço quando
//   * alguém manda mensagem para o nosso número;
//   * muda a situação de uma mensagem que enviamos (enviada, entregue, lida, falhou).
// Documentação: https://developers.facebook.com/docs/whatsapp/cloud-api/webhooks
//
// Segurança: toda chamada vem assinada (cabeçalho X-Hub-Signature-256 = HMAC-SHA256 do corpo
// com o App Secret do app). Sem assinatura válida, a chamada é recusada: ninguém forja mensagem.

import { createHmac, timingSafeEqual } from "node:crypto";

export interface MensagemRecebida {
  idExterno: string;
  remetente: string;
  nome: string | null;
  tipo: string;
  texto: string | null;
  data: Date;
  bruto: unknown;
}

export interface AtualizacaoEntrega {
  idExterno: string;
  status: string; // sent, delivered, read, failed
  data: Date;
  erro: string | null;
}

/** O que o webhook precisa do banco (as funções sirf.fn_com_registrar_*). */
export interface RepositorioWebhook {
  registrarRecebida(m: MensagemRecebida): Promise<number | null>;
  registrarEntrega(a: AtualizacaoEntrega): Promise<boolean>;
}

export interface Resposta {
  status: number;
  corpo: string;
}

// ----------------------------------------------------------------------------
// GET: o "aperto de mão" feito uma vez, quando o webhook é cadastrado na Meta
// ----------------------------------------------------------------------------
export function verificarCadastro(parametros: URLSearchParams, verifyToken: string): Resposta {
  const ok =
    verifyToken !== "" &&
    parametros.get("hub.mode") === "subscribe" &&
    parametros.get("hub.verify_token") === verifyToken;
  return ok ? { status: 200, corpo: parametros.get("hub.challenge") ?? "" } : { status: 403, corpo: "" };
}

// ----------------------------------------------------------------------------
// Assinatura: HMAC-SHA256 do corpo EXATO recebido (por isso usamos o corpo bruto, não o JSON já lido)
// ----------------------------------------------------------------------------
export function assinaturaValida(corpoBruto: Buffer, cabecalho: string | undefined, appSecret: string): boolean {
  if (!appSecret || !cabecalho?.startsWith("sha256=")) return false;
  const esperada = Buffer.from(createHmac("sha256", appSecret).update(corpoBruto).digest("hex"));
  const recebida = Buffer.from(cabecalho.slice("sha256=".length));
  return esperada.length === recebida.length && timingSafeEqual(esperada, recebida);
}

// ----------------------------------------------------------------------------
// Lê o formato da Meta e separa mensagens recebidas e atualizações de entrega
// ----------------------------------------------------------------------------
type Qualquer = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

function textoDaMensagem(m: Qualquer): string | null {
  switch (m.type) {
    case "text":
      return m.text?.body ?? null;
    case "button":
      return m.button?.text ?? null;
    case "interactive":
      return m.interactive?.button_reply?.title ?? m.interactive?.list_reply?.title ?? null;
    default:
      return m[m.type]?.caption ?? null; // imagem/vídeo/documento podem ter legenda
  }
}

const dataUnix = (segundos: unknown) => new Date(Number(segundos) * 1000 || Date.now());

export function extrairEventos(payload: unknown): { mensagens: MensagemRecebida[]; entregas: AtualizacaoEntrega[] } {
  const mensagens: MensagemRecebida[] = [];
  const entregas: AtualizacaoEntrega[] = [];
  const corpo = payload as Qualquer;
  if (corpo?.object !== "whatsapp_business_account") return { mensagens, entregas };

  for (const entrada of corpo.entry ?? []) {
    for (const mudanca of entrada.changes ?? []) {
      if (mudanca.field !== "messages") continue;
      const valor = mudanca.value ?? {};
      const nomes = new Map<string, string>(
        (valor.contacts ?? []).map((c: Qualquer) => [String(c.wa_id), c.profile?.name ?? null]),
      );

      for (const m of valor.messages ?? []) {
        mensagens.push({
          idExterno: String(m.id),
          remetente: String(m.from),
          nome: nomes.get(String(m.from)) ?? null,
          tipo: String(m.type ?? "desconhecido"),
          texto: textoDaMensagem(m),
          data: dataUnix(m.timestamp),
          bruto: m,
        });
      }

      for (const s of valor.statuses ?? []) {
        const erro = (s.errors ?? [])
          .map((e: Qualquer) => `${e.code}: ${e.error_data?.details ?? e.message ?? e.title ?? ""}`)
          .join("; ");
        entregas.push({ idExterno: String(s.id), status: String(s.status), data: dataUnix(s.timestamp), erro: erro || null });
      }
    }
  }
  return { mensagens, entregas };
}

// ----------------------------------------------------------------------------
// POST: confere a assinatura, grava no banco e responde.
// Se o banco falhar, devolve 500: a Meta tenta de novo mais tarde (nada se perde).
// ----------------------------------------------------------------------------
export async function receberEvento(
  corpoBruto: Buffer,
  assinatura: string | undefined,
  appSecret: string,
  repositorio: RepositorioWebhook,
  /** Chamado para cada mensagem NOVA gravada (o chatbot entra aqui). Não bloqueia a resposta à Meta. */
  aoReceber?: (id: number, mensagem: MensagemRecebida) => void,
): Promise<Resposta> {
  if (!assinaturaValida(corpoBruto, assinatura, appSecret)) {
    console.warn("[WHATSAPP] webhook recusado: assinatura inválida");
    return { status: 401, corpo: "" };
  }

  let payload: unknown;
  try {
    payload = JSON.parse(corpoBruto.toString("utf8"));
  } catch {
    return { status: 400, corpo: "" };
  }

  const { mensagens, entregas } = extrairEventos(payload);
  for (const m of mensagens) {
    const id = await repositorio.registrarRecebida(m);
    if (id && aoReceber) aoReceber(id, m);
    console.log(`[WHATSAPP] recebida de ${m.remetente} (${m.tipo})${id ? ` -> #${id}` : " (repetida, ignorada)"}`);
  }
  for (const e of entregas) {
    await repositorio.registrarEntrega(e);
    console.log(`[WHATSAPP] ${e.idExterno.slice(0, 20)}... -> ${e.status}`);
  }
  return { status: 200, corpo: "OK" };
}
