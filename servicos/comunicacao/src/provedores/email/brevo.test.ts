import { describe, expect, it } from "vitest";
import { ErroProvedor } from "../../tipos.js";
import { EmailBrevo } from "./brevo.js";

const mensagem = { id: 7, destino: "fulano@x.com", assunto: "Assunto", corpo: "Olá <b>Fulano</b>", tentativa: 1 };

function brevoCom(status: number, corpo: string, capturar?: (url: string, init: RequestInit) => void) {
  const fetchFalso = (async (url: string, init: RequestInit) => {
    capturar?.(url, init);
    return new Response(corpo, { status });
  }) as unknown as typeof fetch;
  return new EmailBrevo({ apiKey: "chave-teste", remetenteEmail: "sirf@x.com", remetenteNome: "SIRF", fetch: fetchFalso });
}

describe("EmailBrevo", () => {
  it("monta a chamada da API e devolve o messageId", async () => {
    let enviado: { url: string; init: RequestInit } | undefined;
    const brevo = brevoCom(201, JSON.stringify({ messageId: "<abc@brevo>" }), (url, init) => (enviado = { url, init }));

    const r = await brevo.enviar(mensagem);

    expect(r.idExterno).toBe("<abc@brevo>");
    expect(enviado?.url).toBe("https://api.brevo.com/v3/smtp/email");
    expect((enviado?.init.headers as Record<string, string>)["api-key"]).toBe("chave-teste");
    const corpo = JSON.parse(String(enviado?.init.body));
    expect(corpo.to).toEqual([{ email: "fulano@x.com" }]);
    expect(corpo.textContent).toBe("Olá <b>Fulano</b>"); // vai como texto, nunca como HTML
    expect(corpo.htmlContent).toBeUndefined();
  });

  it.each([
    [400, true],   // e-mail inválido / remetente não confirmado: definitivo
    [401, true],   // chave errada: definitivo
    [429, false],  // limite: tenta de novo
    [503, false],  // Brevo fora do ar: tenta de novo
  ])("status %i -> definitivo=%s", async (status, definitivo) => {
    const erro = await brevoCom(status, '{"message":"x"}').enviar(mensagem).catch((e) => e);
    expect(erro).toBeInstanceOf(ErroProvedor);
    expect(erro.definitivo).toBe(definitivo);
  });

  it("exige chave e remetente", () => {
    expect(() => new EmailBrevo({ apiKey: "", remetenteEmail: "a@b.c", remetenteNome: "x" })).toThrow(/BREVO_API_KEY/);
    expect(() => new EmailBrevo({ apiKey: "k", remetenteEmail: "", remetenteNome: "x" })).toThrow(/REMETENTE/);
  });
});
