// Escolhe o provedor de cada canal pela configuração (EMAIL_PROVEDOR=brevo|simulado).
// Novos canais (SMS, WhatsApp) entram aqui sem mexer no resto do serviço.

import { config } from "../config.js";
import type { Provedor } from "../tipos.js";
import { EmailBrevo } from "./email/brevo.js";
import { EmailSimulado } from "./email/simulado.js";

export function provedoresConfigurados(): Provedor[] {
  const provedores: Provedor[] = [];

  switch (config.email.provedor) {
    case "brevo":
      provedores.push(
        new EmailBrevo({
          apiKey: config.email.brevoApiKey,
          remetenteEmail: config.email.remetenteEmail,
          remetenteNome: config.email.remetenteNome,
        }),
      );
      break;
    case "simulado":
      provedores.push(new EmailSimulado());
      break;
    default:
      throw new Error(`EMAIL_PROVEDOR desconhecido: ${config.email.provedor} (use brevo ou simulado).`);
  }

  return provedores;
}
