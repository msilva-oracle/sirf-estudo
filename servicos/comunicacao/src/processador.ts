// Um ciclo de trabalho: reserva um lote na fila, envia cada mensagem e registra o resultado.
// Não sabe qual é o provedor nem fala SQL: recebe os dois prontos (fácil de testar).

import type { Fila } from "./fila.js";
import { ErroProvedor, type Provedor } from "./tipos.js";

export interface ResumoLote {
  enviadas: number;
  reagendadas: number;
  comErro: number;
}

export async function processarLote(fila: Fila, provedor: Provedor, tamanhoLote: number): Promise<ResumoLote> {
  const resumo: ResumoLote = { enviadas: 0, reagendadas: 0, comErro: 0 };
  const mensagens = await fila.reservar(provedor.canal, tamanhoLote);

  for (const mensagem of mensagens) {
    try {
      const { idExterno } = await provedor.enviar(mensagem);
      await fila.registrar(mensagem.id, { sucesso: true, provedor: provedor.nome, idExterno });
      resumo.enviadas++;
      console.log(`[${provedor.canal}] #${mensagem.id} enviada por ${provedor.nome}`);
    } catch (erro) {
      const definitivo = erro instanceof ErroProvedor ? erro.definitivo : false;
      const texto = (erro as Error).message;
      const situacao = await fila.registrar(mensagem.id, {
        sucesso: false,
        provedor: provedor.nome,
        erro: texto,
        definitivo,
      });
      if (situacao === "ERRO") resumo.comErro++;
      else resumo.reagendadas++;
      console.warn(`[${provedor.canal}] #${mensagem.id} falhou (${situacao}): ${texto}`);
    }
  }
  return resumo;
}
