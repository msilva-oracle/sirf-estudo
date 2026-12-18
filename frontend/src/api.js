// Todas as chamadas ao backend passam por aqui.
// O token de sessão fica no sessionStorage: fechou a aba, saiu do sistema.

const CHAVE_TOKEN = 'sirf:token'

export const sessao = {
  token: () => sessionStorage.getItem(CHAVE_TOKEN),
  guardar: (token) => sessionStorage.setItem(CHAVE_TOKEN, token),
  limpar: () => sessionStorage.removeItem(CHAVE_TOKEN),
}

export class ErroApi extends Error {
  constructor(mensagem, status, erros = {}) {
    super(mensagem)
    this.status = status
    this.erros = erros
  }
}

async function requisitar(caminho, opcoes = {}) {
  const token = sessao.token()
  let resposta
  try {
    resposta = await fetch(`/api${caminho}`, {
      ...opcoes,
      headers: {
        'Content-Type': 'application/json',
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
    })
  } catch {
    throw new ErroApi('Não foi possível falar com o servidor. Verifique se a API está rodando na porta 8000.', 0)
  }

  if (resposta.status === 204) return null
  const corpo = await resposta.json().catch(() => null)

  if (resposta.status === 401 && caminho !== '/login') {
    // Sessão vencida ou inválida: o App volta para a tela de entrada
    sessao.limpar()
    window.dispatchEvent(new CustomEvent('sirf:sessao-encerrada', { detail: corpo?.mensagem }))
  }
  if (!resposta.ok) {
    throw new ErroApi(corpo?.mensagem || `Erro ${resposta.status} no servidor.`, resposta.status, corpo?.erros || {})
  }
  return corpo
}

// Baixa um arquivo da API (ex.: PDF) com o token da sessão e entrega ao navegador
async function baixar(caminho) {
  const token = sessao.token()
  let resposta
  try {
    resposta = await fetch(`/api${caminho}`, { headers: token ? { Authorization: `Bearer ${token}` } : {} })
  } catch {
    throw new ErroApi('Não foi possível falar com o servidor.', 0)
  }
  if (!resposta.ok) {
    const corpo = await resposta.json().catch(() => null)
    if (resposta.status === 401) {
      sessao.limpar()
      window.dispatchEvent(new CustomEvent('sirf:sessao-encerrada', { detail: corpo?.mensagem }))
    }
    throw new ErroApi(corpo?.mensagem || `Erro ${resposta.status} no servidor.`, resposta.status, corpo?.erros || {})
  }
  const disposicao = resposta.headers.get('Content-Disposition') || ''
  const nome = decodeURIComponent((disposicao.match(/filename\*=UTF-8''([^;]+)/) || [])[1] || 'arquivo.pdf')
  const url = URL.createObjectURL(await resposta.blob())
  const link = document.createElement('a')
  link.href = url
  link.download = nome
  document.body.appendChild(link)
  link.click()
  link.remove()
  setTimeout(() => URL.revokeObjectURL(url), 60000)
}

const json = (dados) => JSON.stringify(dados)

export const api = {
  entrar: (login, senha) => requisitar('/login', { method: 'POST', body: json({ login, senha }) }),
  sair: () => requisitar('/logout', { method: 'POST' }),
  eu: () => requisitar('/eu'),

  buscarPessoas(filtros, pagina = 1, tamanho = 15) {
    const params = new URLSearchParams({ pagina, tamanho })
    for (const [chave, valor] of Object.entries(filtros)) {
      if (valor) params.set(chave, valor)
    }
    return requisitar(`/pessoas?${params}`)
  },
  obterPessoa: (id) => requisitar(`/pessoas/${id}`),
  criarPessoa: (dados) => requisitar('/pessoas', { method: 'POST', body: json(dados) }),
  alterarPessoa: (id, dados) => requisitar(`/pessoas/${id}`, { method: 'PUT', body: json(dados) }),
  inativarPessoa: (id) => requisitar(`/pessoas/${id}/inativar`, { method: 'POST' }),
  ativarPessoa: (id) => requisitar(`/pessoas/${id}/ativar`, { method: 'POST' }),
  historicoPessoa: (id) => requisitar(`/pessoas/${id}/historico`),

  // Mobiliário - atividades (RF00160 / RF00161)
  buscarAtividades(filtros, pagina = 1, tamanho = 15) {
    const params = new URLSearchParams({ pagina, tamanho })
    for (const [chave, valor] of Object.entries(filtros)) {
      if (valor) params.set(chave, valor)
    }
    return requisitar(`/atividades?${params}`)
  },
  apoioAtividades: () => requisitar('/atividades/apoio'),
  obterAtividade: (id) => requisitar(`/atividades/${id}`),
  criarAtividade: (dados) => requisitar('/atividades', { method: 'POST', body: json(dados) }),
  alterarAtividade: (id, dados) => requisitar(`/atividades/${id}`, { method: 'PUT', body: json(dados) }),
  excluirAtividade: (id) => requisitar(`/atividades/${id}`, { method: 'DELETE' }),
  historicoAtividade: (id) => requisitar(`/atividades/${id}/historico`),

  chat: (pergunta, historico) =>
    requisitar('/chat', { method: 'POST', body: json({ pergunta, historico }) }),

  // Central de comunicação - WhatsApp
  whatsappConversas: () => requisitar('/whatsapp/conversas'),
  whatsappConversa: (telefone) => requisitar(`/whatsapp/conversas/${encodeURIComponent(telefone)}`),
  whatsappEnviar: (dados) => requisitar('/whatsapp/enviar', { method: 'POST', body: json(dados) }),

  // Central de comunicação - e-mail e SMS
  comunicacaoModelos: (canal) => requisitar(`/comunicacao/modelos?canal=${canal}`),
  comunicacaoEnvios: (canal) => requisitar(`/comunicacao/envios?canal=${canal}`),
  comunicacaoEnviar: (dados) => requisitar('/comunicacao/enviar', { method: 'POST', body: json(dados) }),

  // Atendimento ao contribuinte (RF00220 / RF00221 / RF00115)
  atendimentoBuscar(filtros, pagina = 1, tamanho = 15) {
    const params = new URLSearchParams({ pagina, tamanho })
    for (const [chave, valor] of Object.entries(filtros)) {
      if (valor) params.set(chave, valor)
    }
    return requisitar(`/atendimento/cadastros?${params}`)
  },
  atendimentoTributos: () => requisitar('/atendimento/tributos'),
  atendimentoDebitos: (cuniId, data) =>
    requisitar(`/atendimento/cadastros/${cuniId}/debitos${data ? `?data=${data}` : ''}`),
  atendimentoExtrato(cuniId, data, parcelas) {
    const params = new URLSearchParams()
    if (data) params.set('data', data)
    if (parcelas?.length) params.set('parcelas', parcelas.join(','))
    return baixar(`/atendimento/cadastros/${cuniId}/extrato.pdf?${params}`)
  },
  atendimentoLancamento: (lancId) => requisitar(`/atendimento/lancamentos/${lancId}`),
}
