# SIRF - Central de comunicação (Node.js + TypeScript)

Envia as mensagens que estão na fila do Postgres (`sirf.com_notificacoes`).
Hoje: **e-mail** (Brevo ou simulado) e **SMS** (Vonage ou simulado) e **WhatsApp** (Cloud API da Meta ou simulado).

```
Regra no banco / API Python ── sirf.fn_com_enfileirar(...) ──► fila (PENDENTE)
                                                                   │
                        este serviço ── sirf.fn_com_reservar ──────┘
                             │  envia pelo provedor (Brevo...)
                             └── sirf.fn_com_registrar_resultado ──► ENVIADA / PENDENTE (nova tentativa) / ERRO
```

O serviço não tem regra de negócio: quem decide o texto, a validação e as novas tentativas é o banco.

## Pré-requisitos
- Node.js 20.6 ou mais novo (`node -v`)
- `banco/10_comunicacao.sql` rodado no banco

## Variáveis (no `backend/.env`, o mesmo arquivo do Python)
| Variável | Exemplo |
|---|---|
| `DATABASE_URL` | já existe |
| `EMAIL_PROVEDOR` | `simulado` (só mostra no console) ou `brevo` |
| `BREVO_API_KEY` | `xkeysib-...` |
| `BREVO_REMETENTE_EMAIL` | o e-mail confirmado como remetente no Brevo |
| `BREVO_REMETENTE_NOME` | `SIRF - Prefeitura Modelo` |
| `SMS_PROVEDOR` | `vonage`, `simulado` ou vazio (SMS desligado) |
| `VONAGE_API_KEY` / `VONAGE_API_SECRET` | credenciais da Vonage |
| `VONAGE_REMETENTE` | `SIRF` (opcional) |
| `WHATSAPP_PROVEDOR` | `meta`, `simulado` ou vazio (WhatsApp desligado) |
| `WHATSAPP_TOKEN` | token permanente do usuário do sistema (Meta Business) |
| `WHATSAPP_PHONE_NUMBER_ID` | "Identificação do número de telefone" no painel da Meta |
| `WHATSAPP_VERSAO_API` | `v23.0` (opcional) |
| `WHATSAPP_VERIFY_TOKEN` | texto combinado com a Meta ao cadastrar o webhook |
| `WHATSAPP_APP_SECRET` | App Secret do app na Meta (confere a assinatura do webhook) |
| `SIRF_API_URL` | endereço da API Python (o chatbot é avisado lá quando chega mensagem) |
| `COM_INTERVALO_SEGUNDOS` | `15` (opcional) |

## Rodar (na pasta `servicos/comunicacao`)
```
npm install
npm test
npm run dev
```

## Testar um envio direto pelo banco
```sql
SELECT sirf.fn_com_enfileirar('EMAIL', 'seu@email.com', 'TESTE', '{"nome": "Marcio"}');
SELECT id, noti_situacao, noti_tentativas, noti_erro FROM sirf.com_notificacoes ORDER BY id DESC LIMIT 5;
```
