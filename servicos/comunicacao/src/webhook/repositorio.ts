// Grava os eventos do webhook no Postgres, só pelas funções do banco.

import pg from "pg";
import type { AtualizacaoEntrega, MensagemRecebida, RepositorioWebhook } from "./whatsapp.js";

export class RepositorioWebhookPostgres implements RepositorioWebhook {
  constructor(private readonly pool: pg.Pool) {}

  async registrarRecebida(m: MensagemRecebida): Promise<number | null> {
    const { rows } = await this.pool.query<{ id: string | null }>(
      "SELECT sirf.fn_com_registrar_recebida($1, $2, $3, $4, $5, $6, $7) AS id",
      [m.idExterno, m.remetente, m.nome, m.tipo, m.texto, m.data, JSON.stringify(m.bruto)],
    );
    return rows[0]?.id ? Number(rows[0].id) : null;
  }

  async registrarEntrega(a: AtualizacaoEntrega): Promise<boolean> {
    const { rows } = await this.pool.query<{ ok: boolean }>(
      "SELECT sirf.fn_com_registrar_entrega($1, $2, $3, $4) AS ok",
      [a.idExterno, a.status, a.data, a.erro],
    );
    return rows[0]?.ok ?? false;
  }
}
