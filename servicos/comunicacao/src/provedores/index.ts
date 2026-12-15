// Escolhe o provedor de cada canal pela configuração (EMAIL_PROVEDOR=brevo|simulado).
// Novos canais (SMS, WhatsApp) entram aqui sem mexer no resto do serviço.

import { config } from "../config.js";
import type { Provedor } from "../tipos.js";
import { EmailBrevo } from "./email/brevo.js";
import { EmailSimulado } from "./email/simulado.js";
import { SmsSimulado } from "./sms/simulado.js";
import { SmsVonage } from "./sms/vonage.js";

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

  switch (config.sms.provedor) {
    case "vonage":
      provedores.push(
        new SmsVonage({
          apiKey: config.sms.vonageApiKey,
          apiSecret: config.sms.vonageApiSecret,
          remetente: config.sms.remetente,
        }),
      );
      break;
    case "simulado":
      provedores.push(new SmsSimulado());
      break;
    case "":
      break; // SMS desligado
    default:
      throw new Error(`SMS_PROVEDOR desconhecido: ${config.sms.provedor} (use vonage, simulado ou deixe vazio).`);
  }

  return provedores;
}
