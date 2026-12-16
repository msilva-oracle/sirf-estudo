// Serviço da central de comunicação.
//
// Fica rodando e, para cada canal configurado:
//   * a cada COM_INTERVALO_SEGUNDOS processa um lote da fila;
//   * quando o banco avisa (NOTIFY com_notificacoes), processa na hora.
// Também responde:
//   GET  /saude      -> o Render usa para saber se o serviço está de pé
//   POST /processar  -> a API Python chama quando põe algo na fila. No plano gratuito do Render
//                       o serviço "dorme" sem acesso; essa chamada acorda e processa na hora.
//   GET/POST /webhooks/whatsapp -> a Meta entrega mensagens recebidas e confirmações de entrega.
//
// Rodar local:  npm run dev   (lê o backend/.env)

import http from "node:http";
import pg from "pg";
import { config } from "./config.js";
import { FilaPostgres } from "./fila.js";
import { processarLote } from "./processador.js";
import { provedoresConfigurados } from "./provedores/index.js";
import type { Provedor } from "./tipos.js";
import { RepositorioWebhookPostgres } from "./webhook/repositorio.js";
import { receberEvento, verificarCadastro } from "./webhook/whatsapp.js";

const pool = new pg.Pool({ connectionString: config.databaseUrl, max: 3 });
const fila = new FilaPostgres(pool);
const repositorioWebhook = new RepositorioWebhookPostgres(pool);
const provedores = provedoresConfigurados();
const ocupado = new Set<string>(); // evita dois ciclos ao mesmo tempo no mesmo canal

async function ciclo(provedor: Provedor): Promise<void> {
  if (ocupado.has(provedor.canal)) return;
  ocupado.add(provedor.canal);
  try {
    // Repete enquanto vier lote cheio (fila grande), depois espera o próximo ciclo
    for (;;) {
      const r = await processarLote(fila, provedor, config.tamanhoLote);
      const total = r.enviadas + r.reagendadas + r.comErro;
      if (total > 0) console.log(`[${provedor.canal}] lote: ${JSON.stringify(r)}`);
      if (total < config.tamanhoLote) break;
    }
  } catch (erro) {
    console.error(`[${provedor.canal}] erro no ciclo: ${(erro as Error).message}`);
  } finally {
    ocupado.delete(provedor.canal);
  }
}

async function escutarBanco(): Promise<void> {
  // Conexão dedicada ao LISTEN. Se cair, o serviço segue pelo ciclo de tempo e tenta reconectar.
  const cliente = new pg.Client({ connectionString: config.databaseUrl });
  cliente.on("error", (erro) => {
    console.warn(`LISTEN caiu (${erro.message}); reconectando em 30 s`);
    setTimeout(() => void escutarBanco(), 30_000);
  });
  try {
    await cliente.connect();
    await cliente.query("LISTEN com_notificacoes");
    cliente.on("notification", (aviso) => {
      for (const p of provedores) if (p.canal === aviso.payload) void ciclo(p);
    });
    console.log("Escutando avisos do banco (LISTEN com_notificacoes)");
  } catch (erro) {
    console.warn(`Não consegui escutar o banco (${(erro as Error).message}); seguindo só pelo ciclo de tempo`);
    setTimeout(() => void escutarBanco(), 30_000);
  }
}

/** Lê o corpo da requisição sem transformar (o webhook precisa dos bytes exatos para conferir a assinatura). */
function lerCorpo(req: http.IncomingMessage, limite = 1_000_000): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const partes: Buffer[] = [];
    let tamanho = 0;
    req.on("data", (parte: Buffer) => {
      tamanho += parte.length;
      if (tamanho > limite) {
        reject(new Error("corpo grande demais"));
        req.destroy();
      } else partes.push(parte);
    });
    req.on("end", () => resolve(Buffer.concat(partes)));
    req.on("error", reject);
  });
}

async function atender(req: http.IncomingMessage, res: http.ServerResponse): Promise<void> {
  const url = new URL(req.url ?? "/", "http://localhost");

  if (url.pathname === "/saude") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({
      ok: true,
      canais: provedores.map((p) => `${p.canal}:${p.nome}`),
      webhookWhatsapp: Boolean(config.whatsapp.verifyToken && config.whatsapp.appSecret),
    }));
    return;
  }

  if (url.pathname === "/processar" && req.method === "POST") {
    if (!config.chaveProcessar || req.headers["x-comunicacao-chave"] !== config.chaveProcessar) {
      res.writeHead(401).end();
      return;
    }
    for (const p of provedores) void ciclo(p);
    res.writeHead(202, { "content-type": "application/json" });
    res.end(JSON.stringify({ processando: true }));
    return;
  }

  // Webhook do WhatsApp: GET = cadastro na Meta; POST = mensagens e confirmações de entrega
  if (url.pathname === "/webhooks/whatsapp") {
    if (req.method === "GET") {
      const r = verificarCadastro(url.searchParams, config.whatsapp.verifyToken);
      res.writeHead(r.status, { "content-type": "text/plain" }).end(r.corpo);
      return;
    }
    if (req.method === "POST") {
      const corpo = await lerCorpo(req);
      const assinatura = req.headers["x-hub-signature-256"];
      const r = await receberEvento(
        corpo,
        Array.isArray(assinatura) ? assinatura[0] : assinatura,
        config.whatsapp.appSecret,
        repositorioWebhook,
        avisarChatbot,
      );
      res.writeHead(r.status, { "content-type": "text/plain" }).end(r.corpo);
      return;
    }
  }

  res.writeHead(404).end();
}

/** Avisa a API Python que chegou mensagem nova: lá o assistente de IA decide a resposta.
 *  "Dispara e esquece": a Meta precisa da nossa resposta rápido, e a API pode estar acordando. */
function avisarChatbot(id: number): void {
  if (!config.sirfApiUrl) return;
  fetch(`${config.sirfApiUrl}/api/interno/whatsapp/chatbot/${id}`, {
    method: "POST",
    headers: { "x-comunicacao-chave": config.chaveProcessar },
    signal: AbortSignal.timeout(90_000),
  })
    .then((r) => console.log(`[CHATBOT] mensagem #${id} entregue à API (${r.status})`))
    .catch((erro) => console.warn(`[CHATBOT] não consegui avisar a API sobre #${id}: ${(erro as Error).message}`));
}

function iniciarServidor(): void {
  http
    .createServer((req, res) => {
      atender(req, res).catch((erro) => {
        console.error(`Erro em ${req.method} ${req.url}: ${(erro as Error).message}`);
        if (!res.headersSent) res.writeHead(500);
        res.end();
      });
    })
    .listen(config.porta, () => console.log(`Servidor em http://localhost:${config.porta} (/saude, /processar, /webhooks/whatsapp)`));
}

console.log(`Central de comunicação: ${provedores.map((p) => `${p.canal} via ${p.nome}`).join(", ")}`);
iniciarServidor();
void escutarBanco();
for (const p of provedores) {
  void ciclo(p);
  setInterval(() => void ciclo(p), config.intervaloSegundos * 1000);
}

// Encerramento limpo (Ctrl+C ou o Render parando o serviço)
for (const sinal of ["SIGINT", "SIGTERM"] as const) {
  process.on(sinal, () => {
    console.log("Encerrando...");
    void pool.end().finally(() => process.exit(0));
  });
}
