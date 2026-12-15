// Tipos compartilhados da central de comunicação.

export type Canal = "EMAIL" | "SMS" | "WHATSAPP";

/** Uma mensagem reservada na fila (vem da função sirf.fn_com_reservar). */
export interface Mensagem {
  id: number;
  destino: string;
  assunto: string | null;
  corpo: string;
  tentativa: number;
  /** Só WhatsApp: nome do template aprovado pela Meta (vazio = texto livre). */
  template?: string | null;
  idioma?: string | null;
  parametros?: string[] | null;
}

/** O que o provedor devolve quando o envio dá certo. */
export interface ResultadoEnvio {
  idExterno?: string;
}

/**
 * Padrão adapter: o resto do sistema só conhece esta interface.
 * Trocar Brevo por outro fornecedor = escrever outra classe com este mesmo formato.
 */
export interface Provedor {
  readonly nome: string;
  readonly canal: Canal;
  enviar(mensagem: Mensagem): Promise<ResultadoEnvio>;
}

/**
 * Falha no envio.
 * definitivo = true: não adianta tentar de novo (e-mail inválido, chave errada...).
 * definitivo = false: falha passageira (fora do ar, limite por minuto); a fila tenta mais tarde.
 */
export class ErroProvedor extends Error {
  constructor(
    message: string,
    readonly definitivo: boolean,
  ) {
    super(message);
    this.name = "ErroProvedor";
  }
}
