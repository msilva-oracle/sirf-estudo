import { describe, expect, it } from "vitest";
import { ErroProvedor, type Mensagem } from "../../tipos.js";
import { WhatsappMeta } from "./meta.js";

const base: Mensagem = { id: 9, destino: "5516991234567", assunto: null, corpo: "Olá, Marcio!", tentativa: 1 };

function metaCom(status: number, corpo: unknown, capturar?: (url: string, init: RequestInit) => void) {
  const fetchFalso = (async (url: string, init: RequestInit) => {
    capturar?.(url, init);
    return new Response(JSON.stringify(corpo), { status });
  }) as unknown as typeof fetch;
  return new WhatsappMeta({ token: "tok", phoneNumberId: "1447", versaoApi: "v23.0", fetch: fetchFalso });
}

describe("WhatsappMeta", () => {
  it("texto livre: chama o número certo com Bearer e devolve o wamid", async () => {
    let chamada: { url: string; init: RequestInit } | undefined;
    const r = await metaCom(200, { messages: [{ id: "wamid.ABC" }] }, (url, init) => (chamada = { url, init })).enviar(base);
    expect(r.idExterno).toBe("wamid.ABC");
    expect(chamada?.url).toBe("https://graph.facebook.com/v23.0/1447/messages");
    expect((chamada?.init.headers as Record<string, string>).authorization).toBe("Bearer tok");
    const corpo = JSON.parse(String(chamada?.init.body));
    expect(corpo).toMatchObject({ messaging_product: "whatsapp", to: "5516991234567", type: "text", text: { body: "Olá, Marcio!" } });
  });

  it("template sem parâmetros (hello_world)", () => {
    const corpo = WhatsappMeta.montarCorpo({ ...base, template: "hello_world", idioma: "en_US", parametros: null });
    expect(corpo).toMatchObject({ type: "template", template: { name: "hello_world", language: { code: "en_US" } } });
    expect((corpo.template as Record<string, unknown>).components).toBeUndefined();
  });

  it("template com parâmetros vira components.body na ordem", () => {
    const corpo = WhatsappMeta.montarCorpo({ ...base, template: "aviso", idioma: "pt_BR", parametros: ["Marcio", "10/01"] });
    expect((corpo.template as { components: unknown }).components).toEqual([
      { type: "body", parameters: [{ type: "text", text: "Marcio" }, { type: "text", text: "10/01" }] },
    ]);
  });

  it.each([
    [400, 131047, true, "janela de 24 h"],
    [400, 131030, true, "lista de destinatários"],
    [401, 190, true, "token"],
    [429, 130429, false, ""],
    [500, 131000, false, ""],
  ])("HTTP %i código %i -> definitivo=%s", async (status, code, definitivo, dica) => {
    const erro = await metaCom(status, { error: { code, message: "x" } }).enviar(base).catch((e) => e);
    expect(erro).toBeInstanceOf(ErroProvedor);
    expect(erro.definitivo).toBe(definitivo);
    expect(erro.message).toContain(dica);
  });
});
