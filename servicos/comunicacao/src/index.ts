// Serviço da central de comunicação.
//
// Fica rodando e, para cada canal configurado:
//   * a cada COM_INTERVALO_SEGUNDOS processa um lote da fila;
//   * quando o banco avisa (NOTIFY com_notificacoes), processa na hora.
// Também responde:
//   GET  /saude      -> o Render usa para saber se o serviço está de pé
//   POST /processar  -> a API Python chama quando põe algo na fila. No plano gratuito do Render
//                       o serviço "dorme" sem acesso; essa chamada acorda e processa na hora.
//
// Rodar local:  npm run dev   (lê o backend/.env)

import http from "node:http";
import pg from "pg";
import { config } from "./config.js";
import { FilaPostgres } from "./fila.js";
import { processarLote } from "./processador.js";
import { provedoresConfigurados } from "./provedores/index.js";
import type { Provedor } from "./tipos.js";

const pool = new pg.Pool({ connectionString: config.databaseUrl, max: 3 });
const fila = new FilaPostgres(pool);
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

function iniciarSaude(): void {
  http
    .createServer((req, res) => {
      if (req.url === "/saude") {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ ok: true, canais: provedores.map((p) => `${p.canal}:${p.nome}`) }));
      } else if (req.url === "/processar" && req.method === "POST") {
        if (!config.chaveProcessar || req.headers["x-comunicacao-chave"] !== config.chaveProcessar) {
          res.writeHead(401).end();
          return;
        }
        for (const p of provedores) void ciclo(p);
        res.writeHead(202, { "content-type": "application/json" });
        res.end(JSON.stringify({ processando: true }));
      } else {
        res.writeHead(404).end();
      }
    })
    .listen(config.porta, () => console.log(`Saúde em http://localhost:${config.porta}/saude`));
}

console.log(`Central de comunicação: ${provedores.map((p) => `${p.canal} via ${p.nome}`).join(", ")}`);
iniciarSaude();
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
