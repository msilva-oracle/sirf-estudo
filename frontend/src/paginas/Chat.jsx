// Assistente IA: perguntas em português sobre o cadastro de Pessoas, respondidas pelo Gemini ou pelo OpenRouter
import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import { IconeAvancar, IconeChat } from '../componentes/Icones'

const SUGESTOES = [
  'Quantas pessoas físicas e jurídicas temos?',
  'Quantas empresas têm CNPJ alfanumérico? Liste algumas.',
  'Quantas pessoas estão inativas?',
  'Procure pessoas com o nome Silva.',
]

export default function Chat() {
  const [mensagens, setMensagens] = useState([])
  const [texto, setTexto] = useState('')
  const [pensando, setPensando] = useState(false)
  const fim = useRef(null)
  const campo = useRef(null)

  useEffect(() => { campo.current?.focus() }, [])
  useEffect(() => { fim.current?.scrollIntoView({ behavior: 'smooth' }) }, [mensagens, pensando])

  async function enviar(pergunta) {
    pergunta = pergunta.trim()
    if (!pergunta || pensando) return
    // Só vai para a API o histórico "limpo" (sem as mensagens de erro)
    const historico = mensagens.filter((m) => m.papel !== 'erro').map(({ papel, texto }) => ({ papel, texto }))
    setMensagens((atual) => [...atual, { papel: 'usuario', texto: pergunta }])
    setTexto('')
    setPensando(true)
    try {
      const { resposta, modelo } = await api.chat(pergunta, historico)
      setMensagens((atual) => [...atual, { papel: 'assistente', texto: resposta, modelo }])
    } catch (erro) {
      setMensagens((atual) => [...atual, { papel: 'erro', texto: erro.message || 'Não foi possível falar com o assistente.' }])
    } finally {
      setPensando(false)
      campo.current?.focus()
    }
  }

  return (
    <div className="pagina pagina--media">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">Assistente IA</h1>
          <p className="pagina__subtitulo">
            Pergunte sobre o cadastro de Pessoas. A IA consulta o banco (somente leitura) e responde.
          </p>
        </div>
      </header>

      <section className="painel chat">
        <div className="chat__mensagens" aria-live="polite">
          {mensagens.length === 0 && (
            <div className="chat__sugestoes">
              {SUGESTOES.map((s) => (
                <button key={s} type="button" className="chat__sugestao" onClick={() => enviar(s)}>{s}</button>
              ))}
            </div>
          )}
          {mensagens.map((m, i) => (
            <div key={i} className={`chat__balao chat__balao--${m.papel}`}>
              {m.texto}
              {m.modelo && <span className="chat__modelo">{m.modelo}</span>}
            </div>
          ))}
          {pensando && <div className="chat__pensando">Consultando o banco…</div>}
          <div ref={fim} />
        </div>

        <form className="chat__form" onSubmit={(e) => { e.preventDefault(); enviar(texto) }}>
          <input
            ref={campo}
            className="entrada"
            value={texto}
            maxLength={1000}
            placeholder="Ex.: quantas empresas estão ativas?"
            onChange={(e) => setTexto(e.target.value)}
            disabled={pensando}
            aria-label="Sua pergunta"
          />
          <button type="submit" className="botao botao--primario" disabled={pensando || !texto.trim()}>
            <IconeChat /> Enviar <IconeAvancar />
          </button>
        </form>
      </section>
    </div>
  )
}
