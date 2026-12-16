// Central de comunicação - telas de envio de E-MAIL e de SMS (a mesma tela, muda o canal).
// À esquerda o formulário (modelo do banco ou texto livre); à direita os últimos envios,
// que se atualizam sozinhos até virarem ENVIADA ou ERRO.
import { useCallback, useEffect, useMemo, useState } from 'react'
import { api } from '../api'
import { IconeAlerta, IconeAvancar, IconeCheck, IconeRelogio } from '../componentes/Icones'
import './Envios.css'

const ATUALIZAR_A_CADA_MS = 5000

const CANAIS = {
  EMAIL: {
    titulo: 'E-mail',
    subtitulo: 'Envie e-mails pela central de comunicação (Brevo) e acompanhe a situação de cada envio.',
    rotuloDestino: 'E-mail do destinatário',
    exemploDestino: 'fulano@exemplo.com',
    tipoDestino: 'email',
  },
  SMS: {
    titulo: 'SMS',
    subtitulo: 'Envie SMS pela central de comunicação (Vonage) e acompanhe a situação de cada envio.',
    rotuloDestino: 'Celular com DDD',
    exemploDestino: '(11) 99999-9999',
    tipoDestino: 'tel',
  },
}

// Mesma troca de {{variavel}} que a função do banco faz, só para a prévia
function preencher(texto, variaveis) {
  return (texto || '').replace(/\{\{(\w+)\}\}/g, (_, nome) => variaveis[nome] || `{{${nome}}}`)
}

// Quantos SMS a mensagem ocupa: com acento vai como unicode (70 por SMS, 67 se dividir)
function contarSms(texto) {
  const unicode = /[^\x00-\x7F]/.test(texto)
  const [um, varios] = unicode ? [70, 67] : [160, 153]
  const n = texto.length
  return { caracteres: n, partes: n === 0 ? 0 : n <= um ? 1 : Math.ceil(n / varios), unicode }
}

function hora(data) {
  return data ? new Date(data).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }) : ''
}

function Situacao({ envio }) {
  if (envio.situacao === 'ENVIADA') return <span className="envio__estado envio__estado--ok"><IconeCheck width={14} height={14} /> Enviada</span>
  if (envio.situacao === 'ERRO') return <span className="envio__estado envio__estado--erro" title={envio.erro || ''}><IconeAlerta width={14} height={14} /> Erro</span>
  if (envio.situacao === 'PENDENTE' && envio.tentativas > 0) {
    return <span className="envio__estado envio__estado--espera" title={envio.erro || ''}><IconeRelogio width={14} height={14} /> Nova tentativa</span>
  }
  return <span className="envio__estado envio__estado--espera"><IconeRelogio width={14} height={14} /> Na fila</span>
}

export default function Envios({ canal }) {
  const cfg = CANAIS[canal]
  const [modelos, setModelos] = useState([])
  const [envios, setEnvios] = useState([])
  const [modo, setModo] = useState('livre') // livre | modelo
  const [destino, setDestino] = useState('')
  const [assunto, setAssunto] = useState('')
  const [texto, setTexto] = useState('')
  const [codigoModelo, setCodigoModelo] = useState('')
  const [variaveis, setVariaveis] = useState({})
  const [enviando, setEnviando] = useState(false)
  const [erro, setErro] = useState(null)
  const [ok, setOk] = useState(null)

  const modelo = modelos.find((m) => m.codigo === codigoModelo)

  const carregarEnvios = useCallback(() => {
    api.comunicacaoEnvios(canal).then(setEnvios).catch((e) => setErro(e.message))
  }, [canal])

  useEffect(() => {
    api.comunicacaoModelos(canal).then((lista) => {
      setModelos(lista)
      if (lista[0]) setCodigoModelo(lista[0].codigo)
    }).catch((e) => setErro(e.message))
  }, [canal])

  useEffect(() => {
    carregarEnvios()
    const t = setInterval(carregarEnvios, ATUALIZAR_A_CADA_MS)
    return () => clearInterval(t)
  }, [carregarEnvios])

  useEffect(() => { setVariaveis({}) }, [codigoModelo])

  const previa = useMemo(() => {
    if (modo === 'livre') return { assunto, corpo: texto }
    return modelo ? { assunto: preencher(modelo.assunto, variaveis), corpo: preencher(modelo.corpo, variaveis) } : null
  }, [modo, assunto, texto, modelo, variaveis])

  const sms = canal === 'SMS' && previa ? contarSms(previa.corpo) : null
  const faltando = modo === 'modelo' && modelo ? modelo.variaveis.filter((v) => !(variaveis[v] || '').trim()) : []
  const podeEnviar = destino.trim() && !enviando && (modo === 'livre'
    ? texto.trim() && (canal === 'SMS' || assunto.trim())
    : modelo && faltando.length === 0)

  async function enviar(e) {
    e.preventDefault()
    if (!podeEnviar) return
    setEnviando(true)
    setErro(null)
    setOk(null)
    try {
      const dados = modo === 'livre'
        ? { canal, destino, texto, ...(canal === 'EMAIL' ? { assunto } : {}) }
        : { canal, destino, modelo: codigoModelo, variaveis }
      const r = await api.comunicacaoEnviar(dados)
      setOk(`Mensagem #${r.id} na fila. Acompanhe ao lado.`)
      setTexto('')
      setAssunto('')
      setVariaveis({})
      carregarEnvios()
    } catch (e2) {
      setErro(e2.message)
    } finally {
      setEnviando(false)
    }
  }

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">{cfg.titulo}</h1>
          <p className="pagina__subtitulo">{cfg.subtitulo}</p>
        </div>
      </header>

      <div className="envios">
        {/* ---------------- Formulário ---------------- */}
        <form className="painel envios__form" onSubmit={enviar}>
          <label className="envios__campo">
            <span>{cfg.rotuloDestino}</span>
            <input className="entrada" type={cfg.tipoDestino} value={destino} placeholder={cfg.exemploDestino}
                   onChange={(e) => setDestino(e.target.value)} />
          </label>

          <div className="envios__modo" role="tablist" aria-label="Tipo de mensagem">
            <button type="button" role="tab" aria-selected={modo === 'livre'}
                    className={modo === 'livre' ? 'envios__aba envios__aba--ativa' : 'envios__aba'}
                    onClick={() => setModo('livre')}>Texto livre</button>
            <button type="button" role="tab" aria-selected={modo === 'modelo'} disabled={modelos.length === 0}
                    className={modo === 'modelo' ? 'envios__aba envios__aba--ativa' : 'envios__aba'}
                    onClick={() => setModo('modelo')}>Modelo</button>
          </div>

          {modo === 'livre' ? (
            <>
              {canal === 'EMAIL' && (
                <label className="envios__campo">
                  <span>Assunto</span>
                  <input className="entrada" value={assunto} maxLength={200} onChange={(e) => setAssunto(e.target.value)} />
                </label>
              )}
              <label className="envios__campo">
                <span>Mensagem</span>
                <textarea className="entrada" rows={canal === 'EMAIL' ? 8 : 4} value={texto}
                          maxLength={canal === 'SMS' ? 1000 : 10000} onChange={(e) => setTexto(e.target.value)} />
              </label>
            </>
          ) : (
            <>
              <label className="envios__campo">
                <span>Modelo</span>
                <select className="entrada" value={codigoModelo} onChange={(e) => setCodigoModelo(e.target.value)}>
                  {modelos.map((m) => <option key={m.codigo} value={m.codigo}>{m.codigo} - {m.descricao}</option>)}
                </select>
              </label>
              {modelo?.variaveis.map((v) => (
                <label key={v} className="envios__campo">
                  <span>{v}</span>
                  <input className="entrada" value={variaveis[v] || ''}
                         onChange={(e) => setVariaveis((atual) => ({ ...atual, [v]: e.target.value }))} />
                </label>
              ))}
            </>
          )}

          {previa && (previa.corpo || previa.assunto) && (
            <div className="envios__previa" aria-label="Prévia">
              <span className="envios__previa-titulo">Prévia</span>
              {canal === 'EMAIL' && <strong>{previa.assunto}</strong>}
              <p>{previa.corpo}</p>
            </div>
          )}

          {sms && sms.caracteres > 0 && (
            <p className="envios__contador">
              {sms.caracteres} caracteres · {sms.partes} SMS{sms.unicode && ' (com acento: até 70 por SMS)'}
            </p>
          )}

          {erro && <p className="envios__erro" role="alert"><IconeAlerta width={16} height={16} /> {erro}</p>}
          {ok && <p className="envios__ok" role="status"><IconeCheck width={16} height={16} /> {ok}</p>}

          <button type="submit" className="botao botao--primario" disabled={!podeEnviar}>
            {enviando ? 'Enviando…' : <>Enviar {cfg.titulo} <IconeAvancar /></>}
          </button>
        </form>

        {/* ---------------- Últimos envios ---------------- */}
        <section className="painel envios__lista">
          <h2 className="envios__subtitulo">Últimos envios</h2>
          {envios.length === 0 ? (
            <p className="envios__vazio">Nenhum envio ainda.</p>
          ) : (
            <ul>
              {envios.map((e) => (
                <li key={e.id} className="envio">
                  <div className="envio__linha">
                    <strong className="envio__destino">{e.destino}</strong>
                    <Situacao envio={e} />
                  </div>
                  {e.assunto && <span className="envio__assunto">{e.assunto}</span>}
                  <span className="envio__texto">{e.texto}</span>
                  <div className="envio__rodape">
                    <span>#{e.id}</span>
                    <span>{e.modelo}</span>
                    <span>{e.origem}</span>
                    <span>{hora(e.data_envio || e.data_inclusao)}</span>
                  </div>
                  {e.erro && <span className="envio__erro">{e.erro}</span>}
                </li>
              ))}
            </ul>
          )}
        </section>
      </div>
    </div>
  )
}
