// Acesso à fila no Postgres. O serviço NÃO tem regra própria: só chama as funções do banco.

import pg from "pg";
import type { Canal, Mensagem } from "./tipos.js";

export interface Fila {
  reservar(canal: Canal, limite: number): Promise<Mensagem[]>;
  registrar(
    id: number,
    resultado: { sucesso: boolean; provedor: string; idExterno?: string; erro?: string; definitivo?: boolean },
  ): Promise<string | null>;
}

export class FilaPostgres implements Fila {
  constructor(private readonly pool: pg.Pool) {}

  async reservar(canal: Canal, limite: number): Promise<Mensagem[]> {
    const { rows } = await this.pool.query<Mensagem>(
      "SELECT id::int AS id, destino, assunto, corpo, tentativa, template, idioma, parametros FROM sirf.fn_com_reservar($1, $2)",
      [canal, limite],
    );
    return rows;
  }

  async registrar(
    id: number,
    r: { sucesso: boolean; provedor: string; idExterno?: string; erro?: string; definitivo?: boolean },
  ): Promise<string | null> {
    const { rows } = await this.pool.query<{ situacao: string | null }>(
      "SELECT sirf.fn_com_registrar_resultado($1, $2, $3, $4, $5, $6) AS situacao",
      [id, r.sucesso, r.provedor, r.idExterno ?? null, r.erro ?? null, r.definitivo ?? false],
    );
    return rows[0]?.situacao ?? null;
  }
}
