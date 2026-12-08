# Financeiro: porte da `SIRF_FINANCEIRO.PKG_OPERACOES` para o PostgreSQL

A package inteira foi portada **com a mesma lógica do Oracle**, função por função. O objetivo é poder
comparar o resultado dos dois lados antes de mudar qualquer regra. Os bugs encontrados estão marcados no
código com `BUG ORACLE`, continuam lá e estão listados abaixo. Corrigir cada um é um passo separado, com teste.

## Scripts (rodar nesta ordem)

| Script | O que faz | Vai para o Git? |
|---|---|---|
| `05_financeiro_tabelas.sql` | 18 tabelas + sequences (que continuam do número em que o Oracle está) | sim |
| `dados_locais/06_financeiro_dados.sql` | Configuração exportada do Oracle: parâmetros, tributos, encargos, rubricas, 38.145 índices, Selic, feriados, PPI | **não**: é configuração de cliente (convênios bancários de São Carlos) |
| `07_financeiro_operacoes.sql` | A package, como funções no schema `sirf_financeiro` | sim |
| `08_mobiliario.sql` | Cadastro mobiliário (usa a unificação do financeiro) | sim |
| `testes/financeiro_cenario.sql` + `testes/financeiro_operacoes.sql` | Dados **fictícios** e um roteiro que passa por todas as rotinas | sim |

O `06` é gerado a partir do spool do SQL Developer:

```bat
python banco\ferramentas\converte_inserts.py C:\temp\financeiro_dados.sql banco\dados_locais\06_financeiro_dados.sql sirf_financeiro
```

O conversor já põe os INSERTs na ordem das chaves estrangeiras.

## Subir no Neon

1. **Fuso horário (obrigatório).** O Neon roda em UTC. Sem esta configuração, o `sysdate` do porte fica 3 horas
   adiantado: depois das 21h o sistema já considera o dia seguinte, e o atraso, os juros e o vencimento mudam.
   ```sql
   ALTER DATABASE neondb SET timezone = 'America/Sao_Paulo';
   ```
2. O `06` tem 9,5 MB e não cabe no editor web do Neon. Rode tudo pelo `psql`, usando a connection string do Neon:
   ```bat
   set NEON=postgresql://USUARIO:SENHA@HOST.neon.tech/neondb?sslmode=require
   psql "%NEON%" -v ON_ERROR_STOP=1 -f banco\05_financeiro_tabelas.sql
   psql "%NEON%" -v ON_ERROR_STOP=1 -f banco\dados_locais\06_financeiro_dados.sql
   psql "%NEON%" -v ON_ERROR_STOP=1 -f banco\07_financeiro_operacoes.sql
   psql "%NEON%" -v ON_ERROR_STOP=1 -f banco\08_mobiliario.sql
   ```
3. Os testes rodam com dados fictícios e podem ser executados no Neon. **Parcelas reais de contribuinte não vão
   para o Neon**: a comparação com o Oracle (abaixo) é feita só no Postgres local.

## Como o PL/SQL virou PL/pgSQL

| Oracle | PostgreSQL |
|---|---|
| package | schema `sirf_financeiro` |
| `table_rubricas` (array associativo) | `sirf_financeiro.row_rubrica[]` |
| `table_parametros` | `jsonb`, lido com `sirf_financeiro.par(t_parametros, 'NOME')`; parâmetro inexistente dá erro, como no Oracle |
| função `PIPELINED` (`debitos`, `lancamentos`) | `RETURNS SETOF row_parcela`: `SELECT * FROM sirf_financeiro.debitos(10075899, now()::timestamp)` |
| função `RETURN BOOLEAN` com `OUT` | função com `OUT ... , OUT ok boolean`: `SELECT ok, p_msg_erro FROM sirf_financeiro.baixar_parcela(...)` |
| `ROLLBACK` dentro da função | bloco `EXCEPTION` (desfaz **só o que a função fez**, não a transação de quem chamou) |
| `COMMIT` no meio de rotina em lote | `PROCEDURE` com `COMMIT`: `CALL sirf_financeiro.atualiza_divida(NULL)` (rodar fora de transação) |
| `COMMIT` dentro de função (`inserir_unificacao`, boletos, nosso número) | removido: quem confirma é a API, uma vez, no fim |
| `DATE` | `timestamp(0)`, porque o DATE do Oracle guarda hora |
| `sysdate` / `trunc(sysdate)` | `sirf_financeiro.agora()` / `sirf_financeiro.hoje()` |
| `v('APP_USER')` | `sirf_financeiro.usuario_atual()`, que lê o `app.usuario` que a API já define |
| `ADD_MONTHS`, `MONTHS_BETWEEN`, `data - data` | funções com a mesma regra do Oracle (último dia do mês, mês de 31 dias, dias com fração) |
| `texto \|\| NULL` | `concat()`: no Oracle, concatenar NULL não apaga o texto; no Postgres, apaga |
| `ATRIBUI_NUMERO_TJ` com dois overloads | `atribui_numero_tj` (pelo processo judicial) e `atribui_numero_tj_cda` (pela CDA) |
| `PARCELAMENTO` / `PARCELAMENTO_SBS` | um núcleo só (`_parcelamento`) com as duas entradas originais |
| 3 blocos iguais de cota única (997/998/999) | um laço de 1 a 3 |

## Diferenças de comportamento que sobraram (todas para o lado seguro)

- Erro de negócio desfaz só a função, e não a transação inteira de quem chamou.
- Coleção de rubricas vazia não dá erro. No Oracle, `FOR i IN t.first..t.last` com coleção vazia falha.
- `baixar_parcela`: o caso do bug 3 (abaixo) não estoura mais.
- Valores numéricos são iguais, mas a escala pode aparecer maior (por exemplo `1096.6300000`). Na comparação, compare o valor e não o texto.
- Nas mensagens de histórico, números aparecem com ponto (`1096.63`). O Oracle, com o NLS do Brasil, escreve vírgula.

## Bugs encontrados no Oracle (mantidos no porte)

| # | Onde | O que acontece |
|---|---|---|
| 1 | `calcula_encargos` | A troca de JUROS procura o encargo pelo ano da troca de MULTA (`v_troca_multa_ano`). |
| 2 | `calcula_encargos` | Com `HONORARIO_SEM_DESC_PPI = 1`, o honorário sai só sobre multa + juros: as variáveis do principal "sem PPI" nunca recebem valor. (Em São Carlos o parâmetro está em 2, então hoje não dispara.) |
| 3 | `baixar_parcela` | Pagamento a menor fora da tolerância, quando os encargos são maiores ou iguais ao valor pago: a coleção é apagada duas vezes e a segunda leitura dá `ORA-01403`. A baixa falha. |
| 4 | `baixar_parcela` | Na baixa da origem da origem (agregação), a anotação usa o status do acordo, não o da origem. |
| 5 | `atualiza_divida`, `calc_divida_cda` | `v_contador` nunca é somado: dá COMMIT a cada linha, em vez de a cada 1.000. |
| 6 | `alterar_numero_parcela` | Com número repetido, registra o erro mas altera assim mesmo e devolve TRUE. |
| 7 | `encontra_parcela` | Monta a lista de parcelas achadas no histórico e depois apaga essa lista. |
| 8 | `parcelamento` | Passa o código de rubrica já trocado no lugar do `rubr_id`, e a troca acontece duas vezes. |
| 9 | `parcelamento` | Parcela que não está aberta é ignorada sem aviso (as mensagens de cancelada/paga/suspensa nunca disparam, porque o cursor já filtra). Se nenhuma for válida, devolve OK sem criar acordo. |
| 10 | `inscreve_da`, `atualiza_divida`, `judicia_municipal` | Passam a fase no parâmetro `p_adere_ppi` (sem efeito hoje). |
| 11 | `inserir_unificacao`, `codigo_barras_*`, `fnc_gerar_nosso_numero` | COMMIT no meio da transação de quem chamou. |
| 12 | `adiciona_lancamento`, `parcelamento`, `inscreve_da`... | ROLLBACK desfaz também o que a tela tinha feito antes de chamar. Em `inscreve_da_geral`, um lançamento com erro desfazia todos os inscritos desde o último COMMIT. |
| 13 | boletos | Aceitam `tipo_boleto = 'H'`, mas a constraint da `RF_TIPO_TRIBUTO` só permite `F` e `B`. |
| 14 | `calcula_abatimento_encargos` | Se o resíduo passar dos 5 encargos, estoura `ORA-06533`. |

Também tem regra fixa de São Carlos no código: tributo 41 (parcelamento), 43 e 31, convênio 21379 (repactuação),
datas de 2018 da Caixa e cidade "São Carlos" fixa em views do mobiliário.

## O que foi testado (Postgres 16, dados fictícios + configuração real)

- `debitos`: correção, multa e juros da parcela 1 conferidos à mão, centavo por centavo; dívida ativa com honorários; parcela a vencer.
- `parcelamento` (3x) → `debitos` → `codigo_barras_bloqueto` → `baixar_parcela` (abatimento proporcional nas origens) → `estornar` (erro esperado) → `cancelar` acordo.
- `inscreve_da`, `judicia_municipal`, `atribui_numero_tj_cda`, `alterar_*`, `encontra_parcela`, `protesto`, `inserir_unificacao`.
- PPI/REFIS em vigência com `parcelamento_sbs`, e as três rotinas em lote com `CALL`.
- Mobiliário criando contribuinte com `obter_unificacao` + `inserir_unificacao`.

**Ainda não testado:** `codigo_barras_febraban` (nenhum tributo de São Carlos usa FEBRABAN) e a **comparação com o
Oracle usando parcelas reais**, que é o que fecha o porte.

## Comparar com o Oracle (no Postgres local)

1. No Oracle, para um `unif_id` que tenha débito aberto, parcelamento e dívida ativa, rode
   `select * from table(pkg_operacoes.debitos(:unif, date '2026-12-07'))` e as parcelas e a composição dessa unificação (`/*insert*/`).
2. Carregue as parcelas no Postgres **local** e rode `sirf_financeiro.debitos(:unif, timestamp '2026-12-07')`.
3. Compare linha a linha: `vlr_parcela`, `vlr_correcao`, `vlr_multa`, `vlr_juros`, `vlr_honorarios`, `vlr_total`.
