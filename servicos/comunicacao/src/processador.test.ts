import { describe, expect, it } from "vitest";
import type { Fila } from "./fila.js";
import { processarLote } from "./processador.js";
import { ErroProvedor, type Mensagem, type Provedor } from "./tipos.js";

const mensagem = (id: number): Mensagem => ({ id, destino: `p${id}@x.com`, assunto: "A", corpo: "C", tentativa: 1 });

/** Fila em memória que imita as funções do banco. */
function filaFalsa(mensagens: Mensagem[]) {
  const registros: { id: number; sucesso: boolean; definitivo?: boolean; erro?: string }[] = [];
  const fila: Fila = {
    reservar: async () => mensagens,
    registrar: async (id, r) => {
      registros.push({ id, sucesso: r.sucesso, definitivo: r.definitivo, erro: r.erro });
      return r.sucesso ? "ENVIADA" : r.definitivo ? "ERRO" : "PENDENTE";
    },
  };
  return { fila, registros };
}

function provedor(enviar: Provedor["enviar"]): Provedor {
  return { nome: "teste", canal: "EMAIL", enviar };
}

describe("processarLote", () => {
  it("envia e registra sucesso com o id do provedor", async () => {
    const { fila, registros } = filaFalsa([mensagem(1), mensagem(2)]);
    const r = await processarLote(fila, provedor(async (m) => ({ idExterno: `x-${m.id}` })), 10);
    expect(r).toEqual({ enviadas: 2, reagendadas: 0, comErro: 0 });
    expect(registros.map((x) => x.sucesso)).toEqual([true, true]);
  });

  it("falha passageira volta para a fila; definitiva vira erro; uma falha não para o lote", async () => {
    const { fila, registros } = filaFalsa([mensagem(1), mensagem(2), mensagem(3)]);
    const r = await processarLote(
      fila,
      provedor(async (m) => {
        if (m.id === 1) throw new ErroProvedor("fora do ar", false);
        if (m.id === 2) throw new ErroProvedor("e-mail inválido", true);
        return {};
      }),
      10,
    );
    expect(r).toEqual({ enviadas: 1, reagendadas: 1, comErro: 1 });
    expect(registros[0]).toMatchObject({ id: 1, sucesso: false, definitivo: false, erro: "fora do ar" });
    expect(registros[1]).toMatchObject({ id: 2, sucesso: false, definitivo: true });
  });

  it("erro inesperado (não é ErroProvedor) é tratado como passageiro", async () => {
    const { fila, registros } = filaFalsa([mensagem(1)]);
    await processarLote(fila, provedor(async () => { throw new Error("bug"); }), 10);
    expect(registros[0]).toMatchObject({ sucesso: false, definitivo: false });
  });
});
