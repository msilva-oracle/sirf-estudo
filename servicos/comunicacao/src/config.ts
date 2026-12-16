// Configuração lida das variáveis de ambiente.
// Local: o "npm run dev" carrega o backend/.env (mesmo arquivo do Python).
// Render: variáveis cadastradas em Environment.

function texto(nome: string, padrao = ""): string {
  return (process.env[nome] ?? padrao).trim();
}

function numero(nome: string, padrao: number): number {
  const valor = Number(process.env[nome]);
  return Number.isFinite(valor) && valor > 0 ? valor : padrao;
}

export const config = {
  databaseUrl: texto("DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/sirf"),
  porta: numero("PORT", 8100),
  intervaloSegundos: numero("COM_INTERVALO_SEGUNDOS", 15),
  tamanhoLote: numero("COM_TAMANHO_LOTE", 10),
  // Chave combinada com a API Python para chamar POST /processar
  chaveProcessar: texto("COMUNICACAO_CHAVE"),
  // Endereço da API Python: o chatbot é avisado lá quando chega mensagem (mesma chave COMUNICACAO_CHAVE)
  sirfApiUrl: texto("SIRF_API_URL").replace(/\/+$/, ""),

  email: {
    provedor: texto("EMAIL_PROVEDOR", "simulado"), // brevo | simulado
    brevoApiKey: texto("BREVO_API_KEY"),
    remetenteEmail: texto("BREVO_REMETENTE_EMAIL"),
    remetenteNome: texto("BREVO_REMETENTE_NOME", "SIRF - Prefeitura Modelo"),
  },

  sms: {
    provedor: texto("SMS_PROVEDOR"), // vonage | simulado | vazio (canal desligado: as mensagens esperam na fila)
    vonageApiKey: texto("VONAGE_API_KEY"),
    vonageApiSecret: texto("VONAGE_API_SECRET"),
    remetente: texto("VONAGE_REMETENTE", "SIRF"),
  },

  whatsapp: {
    provedor: texto("WHATSAPP_PROVEDOR"), // meta | simulado | vazio (canal desligado)
    token: texto("WHATSAPP_TOKEN"), // token permanente do usuário do sistema
    phoneNumberId: texto("WHATSAPP_PHONE_NUMBER_ID"),
    versaoApi: texto("WHATSAPP_VERSAO_API", "v23.0"),
    // Webhook (receber mensagens): texto combinado com a Meta no cadastro do webhook
    verifyToken: texto("WHATSAPP_VERIFY_TOKEN"),
    // App Secret do app na Meta (Configurações do app > Básico): confere a assinatura de cada chamada
    appSecret: texto("WHATSAPP_APP_SECRET"),
  },
};
