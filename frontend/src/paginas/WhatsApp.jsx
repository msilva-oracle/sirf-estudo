// Central de comunicação - WhatsApp: conversas com os contribuintes, como no celular.
// À esquerda a lista de conversas; à direita as mensagens enviadas e recebidas.
// A tela se atualiza sozinha (as respostas chegam pelo webhook da Meta).
import { useCallback, useEffect, useRef, useState } from 'react'
import { api } from '../api'
import './WhatsApp.css'
import { IconeAlerta, IconeAvancar, IconeMais, IconeRelogio } from '../componentes/Icones'

const ATUALIZAR_A_CADA_MS = 5000

function formatarTelefone(t) {
  const d = String(t || '').replace(/\D/g, '')
  if (d.length === 13) return `+${d.slice(0, 2)} (${d.slice(2, 4)}) ${d.slice(4, 9)}-${d.slice(9)}`
  if (d.length === 12) return `+${d.slice(0, 2)} (${d.slice(2, 4)}) ${d.slice(4, 8)}-${d.slice(8)}`
  return t
}

function hora(data) {
  const d = new Date(data)
  const hoje = new Date()
  const mesmoDia = d.toDateString() === hoje.toDateString()
  return mesmoDia
    ? d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })
    : d.toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })
}

// Situação de uma mensagem enviada, no estilo do WhatsApp
function Situacao({ m }) {
  if (m.situacao === 'ERRO' || m.entrega === 'failed') {
    return <span className="zap__estado zap__estado--erro" title={m.erro || 'Erro no envio'}><IconeAlerta width={14} height={14} /> erro</span>
  }
  if (m.situacao === 'PENDENTE' || m.situacao === 'ENVIANDO') {
    return <span className="zap__estado" title="Na fila da central de comunicação"><IconeRelogio width={14} height={14} /></span>
  }
  if (m.entrega === 'read') return <span className="zap__estado zap__estado--lida" title="Lida">✓✓</span>
  if (m.entrega === 'delivered') return <span className="zap__estado" title="Entregue">✓✓</span>
  return <span className="zap__estado" title="Enviada">✓</span>
}

export default function WhatsApp() {
  const [conversas, setConversas] = useState([])
  const [selecionado, setSelecionado] = useState(null) // telefone
  const [detalhe, setDetalhe] = useState(null)
  const [texto, setTexto] = useState('')
  const [novoTelefone, setNovoTelefone] = useState('')
  const [enviando, setEnviando] = useState(false)
  const [erro, setErro] = useState(null)
  const fim = useRef(null)

  const carregarConversas = useCallback(() => {
    api.whatsappConversas().then(setConversas).catch((e) => setErro(e.message))
  }, [])

  const carregarDetalhe = useCallback(() => {
    if (!selecionado) return
    api.whatsappConversa(selecionado).then(setDetalhe).catch((e) => setErro(e.message))
  }, [selecionado])

  // Atualização automática: lista e conversa aberta
  useEffect(() => {
    carregarConversas()
    const t = setInterval(carregarConversas, ATUALIZAR_A_CADA_MS)
    return () => clearInterval(t)
  }, [carregarConversas])

  useEffect(() => {
    setDetalhe(null)
    carregarDetalhe()
    const t = setInterval(carregarDetalhe, ATUALIZAR_A_CADA_MS)
    return () => clearInterval(t)
  }, [carregarDetalhe])

  const qtdMensagens = detalhe?.mensagens.length ?? 0
  useEffect(() => { fim.current?.scrollIntoView({ behavior: 'smooth' }) }, [qtdMensagens])

  async function enviar(dados) {
    setEnviando(true)
    setErro(null)
    try {
      await api.whatsappEnviar({ telefone: selecionado, ...dados })
      setTexto('')
      carregarDetalhe()
      carregarConversas()
    } catch (e) {
      setErro(e.message)
    } finally {
      setEnviando(false)
    }
  }

  function abrirNova(e) {
    e.preventDefault()
    const d = novoTelefone.replace(/\D/g, '')
    if (d.length < 10) { setErro('Informe o telefone com DDD.'); return }
    setSelecionado(d.length <= 11 ? `55${d}` : d)
    setNovoTelefone('')
  }

  const janelaAberta = detalhe?.janela_aberta

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">WhatsApp</h1>
          <p className="pagina__subtitulo">
            Central de comunicação: envie mensagens e acompanhe as respostas dos contribuintes.
          </p>
        </div>
      </header>

      {erro && <div className="zap__erro" role="alert"><IconeAlerta /> {erro}</div>}

      <section className="painel zap">
        {/* ---------------- Lista de conversas ---------------- */}
        <aside className="zap__lista">
          <form className="zap__nova" onSubmit={abrirNova}>
            <input
              className="entrada"
              value={novoTelefone}
              onChange={(e) => setNovoTelefone(e.target.value)}
              placeholder="Novo: (11) 99999-9999"
              aria-label="Telefone para nova conversa"
            />
            <button type="submit" className="botao botao--icone" title="Abrir conversa"><IconeMais /></button>
          </form>

          {conversas.length === 0 && <p className="zap__vazio">Nenhuma conversa ainda.</p>}
          <ul>
            {conversas.map((c) => (
              <li key={c.telefone}>
                <button
                  type="button"
                  className={`zap__item${c.telefone === selecionado ? ' zap__item--ativo' : ''}`}
                  onClick={() => setSelecionado(c.telefone)}
                >
                  <span className="zap__avatar" aria-hidden="true">{(c.nome || '#').slice(0, 1).toUpperCase()}</span>
                  <span className="zap__resumo">
                    <span className="zap__nome">{c.nome || formatarTelefone(c.telefone)}</span>
                    <span className="zap__previa">
                      {c.ultima_direcao === 'ENVIADA' && 'Você: '}{c.ultima_mensagem}
                    </span>
                  </span>
                  <span className="zap__meta">
                    <span>{hora(c.ultima_data)}</span>
                    {c.nao_respondidas > 0 && <span className="zap__contador">{c.nao_respondidas}</span>}
                  </span>
                </button>
              </li>
            ))}
          </ul>
        </aside>

        {/* ---------------- Conversa aberta ---------------- */}
        <div className="zap__conversa">
          {!selecionado ? (
            <div className="zap__vazio zap__vazio--grande">Selecione uma conversa ou informe um telefone para começar.</div>
          ) : (
            <>
              <header className="zap__cabecalho">
                <div>
                  <strong>{detalhe?.nome || formatarTelefone(selecionado)}</strong>
                  {detalhe?.nome && <small>{formatarTelefone(selecionado)}</small>}
                </div>
                <span className={`zap__janela${janelaAberta ? ' zap__janela--aberta' : ''}`}>
                  {janelaAberta
                    ? `Janela aberta até ${hora(detalhe.janela_ate)}`
                    : 'Janela fechada: só template aprovado'}
                </span>
              </header>

              <div className="zap__mensagens" aria-live="polite">
                {!detalhe && <p className="carregando">Carregando…</p>}
                {detalhe?.mensagens.length === 0 && <p className="zap__vazio">Nenhuma mensagem com este número.</p>}
                {detalhe?.mensagens.map((m) => (
                  <div key={`${m.direcao}-${m.id}`} className={`zap__balao zap__balao--${m.direcao === 'ENVIADA' ? 'enviada' : 'recebida'}`}>
                    <span className="zap__texto">{m.texto}</span>
                    <span className="zap__rodape">
                      {m.direcao === 'ENVIADA' && m.origem?.startsWith('CHATBOT') && <span className="zap__robo" title="Respondida pelo atendente virtual">🤖 robô</span>}
                      {m.direcao === 'ENVIADA' && m.origem?.startsWith('SIRF:') && <span className="zap__humano" title="Enviada pela tela">{m.origem.slice(5)}</span>}
                      {m.direcao === 'RECEBIDA' && ['ENCAMINHADA', 'ERRO'].includes(m.origem) && m.situacao === 'NOVA' && <span className="zap__atendente">aguarda atendente</span>}
                      {m.direcao === 'ENVIADA' && m.modelo && m.modelo !== 'LIVRE' && <span className="zap__modelo">{m.modelo}</span>}
                      {hora(m.data)}
                      {m.direcao === 'ENVIADA' && <Situacao m={m} />}
                    </span>
                    {m.erro && <span className="zap__detalhe-erro">{m.erro}</span>}
                  </div>
                ))}
                <div ref={fim} />
              </div>

              {janelaAberta ? (
                <form className="zap__escrever" onSubmit={(e) => { e.preventDefault(); if (texto.trim()) enviar({ texto }) }}>
                  <textarea
                    className="entrada"
                    rows={2}
                    maxLength={4096}
                    value={texto}
                    placeholder="Escreva uma mensagem"
                    onChange={(e) => setTexto(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); if (texto.trim()) enviar({ texto }) }
                    }}
                    disabled={enviando}
                    aria-label="Mensagem"
                  />
                  <button type="submit" className="botao botao--primario" disabled={enviando || !texto.trim()}>
                    Enviar <IconeAvancar />
                  </button>
                </form>
              ) : (
                <div className="zap__escrever zap__escrever--fechada">
                  <p>
                    Pela regra do WhatsApp, a prefeitura só pode mandar texto livre até 24 h depois da última
                    mensagem da pessoa. Para iniciar a conversa, envie um template aprovado pela Meta.
                  </p>
                  <button type="button" className="botao botao--primario" disabled={enviando}
                          onClick={() => enviar({ modelo: 'HELLO_WORLD' })}>
                    Enviar template hello_world
                  </button>
                </div>
              )}
            </>
          )}
        </div>
      </section>
    </div>
  )
}
