# SIRF — Cadastro de Pessoas (PostgreSQL + FastAPI + React)

Versão nova das páginas **RF00016** (pesquisa) e **RF00017** (ficha) do SIRF em APEX,
com login, menu e histórico de alterações.

```
sirf/
├── banco/       scripts do PostgreSQL (rodar na ordem)
├── backend/     API em Python (FastAPI)
└── frontend/    telas em React (JavaScript)
```

## 1. Banco de dados

No pgAdmin, abra o **Query Tool** no banco `sirf` e rode, **nesta ordem**
(abrir arquivo → F5):

| Script | O que faz |
|---|---|
| `00_drop_pessoas.sql` | Apaga a tabela `pessoas` da primeira versão |
| `01_rf_pessoas.sql` | Cria a `rf_pessoas`, as funções de CPF/CNPJ e o histórico |
| `02_usuarios.sql` | Cria usuários e sessões, com o usuário ADMIN |
| `03_popular_rf_pessoas.sql` | Popula 1.003 pessoas fictícias (CPF, CNPJ numérico e alfanumérico) |

## 2. Backend (API)

Precisa do **Python 3.11 ou mais novo**. No Prompt de Comando:

```bat
cd sirf\backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env
```

Abra o arquivo `.env` e troque `SUA_SENHA` pela senha do seu PostgreSQL. Depois:

```bat
uvicorn app.main:app --reload
```

Para conferir, abra http://localhost:8000/docs: aparece a documentação da API.
Deixe essa janela aberta.

## 3. Frontend (telas)

Precisa do **Node.js 20 ou mais novo**. Em **outro** Prompt de Comando:

```bat
cd sirf\frontend
npm install
npm run dev
```

Abra http://localhost:5173.

## 4. Entrar

- Usuário: **ADMIN**
- Senha: **Sirf@2026**

Troque a senha no primeiro uso (na pasta `backend`, com o `.venv` ativado):

```bat
python -m app.usuarios senha ADMIN
```

Para criar outro usuário:

```bat
python -m app.usuarios criar MARIA.SILVA "Maria da Silva"
```

## 5. Testes

Na pasta `backend`, com o `.venv` ativado:

```bat
pytest
```

## Problemas comuns

- **"Não foi possível conectar ao banco"**: confira o `DATABASE_URL` no `backend\.env` e se o PostgreSQL está rodando.
- **"Não foi possível falar com o servidor"** na tela: a API (passo 2) não está rodando.
- **PowerShell não deixa ativar o `.venv`**: use o Prompt de Comando (cmd) ou rode uma vez
  `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

## Como o código está organizado (visão de arquiteto)

| Camada | Arquivo | Responsabilidade |
|---|---|---|
| Rotas HTTP | `backend/app/main.py` | Recebe a requisição, exige login, devolve JSON |
| Contrato | `backend/app/esquemas.py` | Formato e tamanho dos campos que entram e saem |
| Casos de uso | `backend/app/servico.py` | Junta regras e dados (cadastrar, alterar, inativar, entrar) |
| Regras | `backend/app/regras.py`, `documentos.py` | Regras da RF00016/RF00017, CPF e CNPJ alfanumérico. Sem banco, testadas isoladamente |
| Dados | `backend/app/repositorio.py` | Todo o SQL do sistema, num lugar só |
| Banco | `banco/01_rf_pessoas.sql` | Última barreira: dígito verificador, unicidade, auditoria e histórico |

Correções em relação ao APEX/Oracle:

- CPF/CNPJ duplicado é bloqueado também na **alteração**, e não só na inclusão.
- O dígito verificador é conferido **no servidor e no banco**; no APEX era só no navegador.
- O CPF é texto, sem perder os zeros à esquerda.
- O histórico registra a inclusão, guarda o código na exclusão e cobre **todas** as colunas.
- Senhas guardadas com hash PBKDF2; o token de sessão fica só como hash no banco.

## API de integração (OAuth2, como no ORDS)

Outros sistemas usam a API com **client credentials** e **token opaco de 1 hora**.

1. Crie as tabelas e a função: rode `banco/09_api_oauth.sql` (local e no Neon).
2. Cadastre um sistema cliente (na pasta `backend`, com o `.venv` ativado):
   `python -m app.api_clientes criar TESTE "Cliente de teste" indicadores:ler,assistente:perguntar`
   O `client_secret` aparece uma vez só.
3. Pegue o token: `curl -u CLIENT_ID:CLIENT_SECRET -d grant_type=client_credentials http://localhost:8000/oauth/token`
4. Use: `curl -H "Authorization: Bearer TOKEN" http://localhost:8000/api/v1/indicadores/pessoas`
5. Venceu (1 hora)? Peça outro token no passo 3.

Pelo navegador: `http://localhost:8000/docs`, botão **Authorize**.
Outros comandos: `python -m app.api_clientes listar | novo-secret | escopos | desativar | ativar`.
