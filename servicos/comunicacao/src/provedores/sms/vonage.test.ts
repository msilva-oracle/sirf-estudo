import { describe, expect, it } from "vitest";
import { ErroProvedor } from "../../tipos.js";
import { SmsVonage } from "./vonage.js";

const mensagem = (corpo = "Teste SIRF") => ({ id: 3, destino: "5516991234567", assunto: null, corpo, tentativa: 1 });

function vonageCom(status: number, corpo: unknown, capturar?: (init: RequestInit) => void) {
  const fetchFalso = (async (_url: string, init: RequestInit) => {
    capturar?.(init);
    return new Response(typeof corpo === "string" ? corpo : JSON.stringify(corpo), { status });
  }) as unknown as typeof fetch;
  return new SmsVonage({ apiKey: "chave", apiSecret: "segredo", remetente: "SIRF", fetch: fetchFalso });
}

describe("SmsVonage", () => {
  it("manda o mesmo corpo da procedure, com Basic auth, e devolve o message-id", async () => {
    let init: RequestInit | undefined;
    const r = await vonageCom(200, { messages: [{ status: "0", "message-id": "abc123" }] }, (i) => (init = i))
      .enviar(mensagem());
    expect(r.idExterno).toBe("abc123");
    const corpo = new URLSearchParams(String(init?.body));
    expect(corpo.get("from")).toBe("SIRF");
    expect(corpo.get("to")).toBe("5516991234567");
    expect(corpo.get("text")).toBe("Teste SIRF");
    expect(corpo.get("type")).toBeNull();
    const auth = (init?.headers as Record<string, string>).authorization;
    expect(Buffer.from(auth.replace("Basic ", ""), "base64").toString()).toBe("chave:segredo");
  });

  it("acentos vão como unicode", async () => {
    let init: RequestInit | undefined;
    await vonageCom(200, { messages: [{ status: "0" }] }, (i) => (init = i)).enviar(mensagem("Seu débito vence"));
    expect(new URLSearchParams(String(init?.body)).get("type")).toBe("unicode");
  });

  it.each([
    ["1", false],   // limite por segundo: tenta de novo
    ["5", false],   // erro interno da Vonage: tenta de novo
    ["4", true],    // credencial inválida: definitivo
    ["29", true],   // número fora da lista de teste: definitivo
  ])("status Vonage %s -> definitivo=%s", async (status, definitivo) => {
    const erro = await vonageCom(200, { messages: [{ status, "error-text": "x" }] }).enviar(mensagem()).catch((e) => e);
    expect(erro).toBeInstanceOf(ErroProvedor);
    expect(erro.definitivo).toBe(definitivo);
    expect(erro.message).toContain(`Status: ${status}`);
  });

  it("HTTP 500 da Vonage é passageiro", async () => {
    const erro = await vonageCom(500, "fora").enviar(mensagem()).catch((e) => e);
    expect(erro.definitivo).toBe(false);
  });
});
