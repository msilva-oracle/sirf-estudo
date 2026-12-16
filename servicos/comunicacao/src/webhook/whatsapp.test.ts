import { createHmac } from "node:crypto";
import { describe, expect, it } from "vitest";
import {
  assinaturaValida,
  extrairEventos,
  receberEvento,
  verificarCadastro,
  type AtualizacaoEntrega,
  type MensagemRecebida,
} from "./whatsapp.js";

const SEGREDO = "app-secret-teste";
const assinar = (corpo: Buffer) => "sha256=" + createHmac("sha256", SEGREDO).update(corpo).digest("hex");

// Formato real que a Meta manda (resumido)
const payloadMensagem = {
  object: "whatsapp_business_account",
  entry: [{
    id: "WABA",
    changes: [{
      field: "messages",
      value: {
        messaging_product: "whatsapp",
        metadata: { phone_number_id: "1447" },
        contacts: [{ profile: { name: "Marcio" }, wa_id: "5511958970560" }],
        messages: [{ from: "5511958970560", id: "wamid.IN1", timestamp: "1797452166", type: "text", text: { body: "oi" } }],
      },
    }],
  }],
};

const payloadStatus = {
  object: "whatsapp_business_account",
  entry: [{
    changes: [{
      field: "messages",
      value: {
        statuses: [
          { id: "wamid.OUT1", status: "delivered", timestamp: "1797452170", recipient_id: "5511958970560" },
          { id: "wamid.OUT2", status: "failed", timestamp: "1797452171", errors: [{ code: 131047, title: "Re-engagement message" }] },
        ],
      },
    }],
  }],
};

function repositorioFalso() {
  const recebidas: MensagemRecebida[] = [];
  const entregas: AtualizacaoEntrega[] = [];
  return {
    recebidas,
    entregas,
    repo: {
      registrarRecebida: async (m: MensagemRecebida) => (recebidas.push(m), recebidas.length),
      registrarEntrega: async (e: AtualizacaoEntrega) => (entregas.push(e), true),
    },
  };
}

describe("verificação do cadastro (GET)", () => {
  it("devolve o challenge quando o verify token bate", () => {
    const p = new URLSearchParams({ "hub.mode": "subscribe", "hub.verify_token": "tok", "hub.challenge": "123" });
    expect(verificarCadastro(p, "tok")).toEqual({ status: 200, corpo: "123" });
  });
  it("recusa token errado ou token não configurado", () => {
    const p = new URLSearchParams({ "hub.mode": "subscribe", "hub.verify_token": "x", "hub.challenge": "123" });
    expect(verificarCadastro(p, "tok").status).toBe(403);
    expect(verificarCadastro(new URLSearchParams({ "hub.mode": "subscribe", "hub.verify_token": "" }), "").status).toBe(403);
  });
});

describe("assinatura", () => {
  const corpo = Buffer.from('{"a":1}');
  it("aceita a assinatura certa e recusa as erradas", () => {
    expect(assinaturaValida(corpo, assinar(corpo), SEGREDO)).toBe(true);
    expect(assinaturaValida(Buffer.from('{"a":2}'), assinar(corpo), SEGREDO)).toBe(false); // corpo alterado
    expect(assinaturaValida(corpo, undefined, SEGREDO)).toBe(false);
    expect(assinaturaValida(corpo, assinar(corpo), "")).toBe(false); // segredo não configurado
  });
});

describe("extrairEventos", () => {
  it("lê mensagem de texto com nome do perfil e data", () => {
    const { mensagens } = extrairEventos(payloadMensagem);
    expect(mensagens).toHaveLength(1);
    expect(mensagens[0]).toMatchObject({ idExterno: "wamid.IN1", remetente: "5511958970560", nome: "Marcio", tipo: "text", texto: "oi" });
    expect(mensagens[0].data.getTime()).toBe(1797452166000);
  });
  it("lê atualizações de entrega, com o erro quando falha", () => {
    const { entregas } = extrairEventos(payloadStatus);
    expect(entregas.map((e) => e.status)).toEqual(["delivered", "failed"]);
    expect(entregas[1].erro).toContain("131047");
  });
  it("ignora o que não é do WhatsApp", () => {
    expect(extrairEventos({ object: "page" })).toEqual({ mensagens: [], entregas: [] });
  });
});

describe("receberEvento (POST)", () => {
  it("avisa o chatbot só das mensagens novas (repetidas não)", async () => {
    const avisados: number[] = [];
    const corpo = Buffer.from(JSON.stringify(payloadMensagem));
    const repoNovo = { registrarRecebida: async () => 42, registrarEntrega: async () => true };
    await receberEvento(corpo, assinar(corpo), SEGREDO, repoNovo, (id) => avisados.push(id));
    const repoRepetido = { registrarRecebida: async () => null, registrarEntrega: async () => true };
    await receberEvento(corpo, assinar(corpo), SEGREDO, repoRepetido, (id) => avisados.push(id));
    expect(avisados).toEqual([42]);
  });

  it("assinatura válida: grava mensagens e entregas", async () => {
    const { repo, recebidas, entregas } = repositorioFalso();
    const corpo = Buffer.from(JSON.stringify(payloadMensagem));
    expect((await receberEvento(corpo, assinar(corpo), SEGREDO, repo)).status).toBe(200);
    expect(recebidas).toHaveLength(1);

    const corpo2 = Buffer.from(JSON.stringify(payloadStatus));
    await receberEvento(corpo2, assinar(corpo2), SEGREDO, repo);
    expect(entregas).toHaveLength(2);
  });
  it("assinatura inválida: 401 e nada gravado", async () => {
    const { repo, recebidas } = repositorioFalso();
    const corpo = Buffer.from(JSON.stringify(payloadMensagem));
    expect((await receberEvento(corpo, "sha256=falsa", SEGREDO, repo)).status).toBe(401);
    expect(recebidas).toHaveLength(0);
  });
  it("erro no banco propaga (o servidor responde 500 e a Meta reenvia)", async () => {
    const corpo = Buffer.from(JSON.stringify(payloadMensagem));
    const repo = { registrarRecebida: async () => { throw new Error("banco fora"); }, registrarEntrega: async () => true };
    await expect(receberEvento(corpo, assinar(corpo), SEGREDO, repo)).rejects.toThrow("banco fora");
  });
});
