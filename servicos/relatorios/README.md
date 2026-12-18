# Serviço de relatórios (JasperReports)

Gera os relatórios `.jrxml` do SIRF direto no PostgreSQL (Neon) e devolve o PDF.
Primeiro relatório migrado: **RF0022103 – Extrato de débitos** (tela RF00221).

```
Tela (React) ──► API Python ──(X-Chave-Relatorios)──► este serviço (Java 17 + JasperReports 6.20.6) ──JDBC──► Neon
```

- A API continua dona do login. Ela chama este serviço com uma chave compartilhada, e o
  serviço não fica exposto ao usuário.
- Se o serviço estiver fora do ar, a API gera o extrato com o PDF próprio dela
  (`backend/app/atendimento/extrato.py`). O cabeçalho `X-Gerado-Por` da resposta diz quem gerou:
  `jasper` ou `api`.
- As regras ficam no banco (`banco/18_relatorio_extrato.sql`) e o `.jrxml` só faz
  `SELECT * FROM sirf.fn_extrato_...`. É o mesmo papel que a PACK_SIRF tinha no Oracle.

## Endpoints

| Método | Caminho | |
|---|---|---|
| GET | `/saude` | `ok` (health check do Render) |
| GET | `/relatorios/RF0022103.pdf?P_CUNI_ID=..&P_DATA=dd/mm/aaaa&P_USUARIO=..&P_LGPD=S/N&P_PARCELAS=1,2` | PDF |

Todos os parâmetros `P_*` vão para o relatório. Sem o cabeçalho `X-Chave-Relatorios` certo, a resposta é 401.

## Variáveis de ambiente

| Variável | |
|---|---|
| `DATABASE_URL` | a mesma string do Neon que a API usa (`postgresql://...?sslmode=require`) |
| `RELATORIOS_CHAVE` | segredo com 16 caracteres ou mais, igual ao configurado na API |
| `PORT` | o Render define |

Na API (Render, serviço Python): `RELATORIOS_URL=https://<este-serviço>.onrender.com` e a mesma `RELATORIOS_CHAVE`.

## Editar o relatório no Jaspersoft Studio

1. Instale o **Jaspersoft Studio 6.20.x**, a mesma linha de versão do servidor.
2. Abra `relatorios/RF0022103.jrxml`.
3. Crie um *Data Adapter* do tipo **Database JDBC Connection**:
   - Driver: `org.postgresql.Driver`
   - URL: `jdbc:postgresql://<host-do-neon>/neondb?sslmode=require`
   - Usuário e senha: os do Neon
   - Nome do adapter: `SIRF Neon`. O `.jrxml` já aponta para esse nome.

   O adapter fica salvo no seu workspace do Studio e **não vai para o git**.
4. Para pré-visualizar: aba *Preview*, com `P_CUNI_ID` (cadastro) e `P_DATA` (ex.: `18/12/2026`).
5. Salve o `.jrxml`, faça commit e push. O Render recompila na subida, e um erro de layout aparece no log do deploy.

As expressões estão em **Java** (`language="java"`): compare texto com `"x".equals($F{CAMPO})`, não com `==`.

## Rodar local

```bash
cd servicos/relatorios
mvn package
DATABASE_URL=postgresql://... RELATORIOS_CHAVE=uma-chave-bem-grande java -jar target/sirf-relatorios.jar
curl -H "X-Chave-Relatorios: uma-chave-bem-grande" "http://localhost:8080/relatorios/RF0022103.pdf?P_CUNI_ID=123&P_DATA=18/12/2026" -o extrato.pdf
```

## O que ainda não foi portado do RF0022103 original

- QR Code da certidão (`rf_certidoes_emitidas`).
- Dados do imobiliário: lote, quadra, proprietário, compromissário e CIB.
- Débitos de sentença judicial (`PKG_SENTENCA_JUDICIAL`).
- O subrelatório de cabeçalho do cliente, trocado por um cabeçalho próprio.

Voltam quando esses módulos forem migrados.
