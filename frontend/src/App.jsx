import { useEffect, useState } from 'react'
import { api, sessao } from './api'
import { navegar, useRota } from './rotas'
import Login from './paginas/Login'
import Menu from './paginas/Menu'
import Pesquisa from './paginas/Pesquisa'
import Ficha from './paginas/Ficha'
import Chat from './paginas/Chat'
import { IconeGrade, IconeSair } from './componentes/Icones'

function iniciais(nome) {
  return (nome || '?').split(/\s+/).filter(Boolean).slice(0, 2).map((p) => p[0]).join('').toUpperCase()
}

export default function App() {
  const { caminho, params } = useRota()
  const [usuario, setUsuario] = useState(null)
  const [verificando, setVerificando] = useState(Boolean(sessao.token()))
  const [avisoSessao, setAvisoSessao] = useState(null)

  // Se já existe um token nesta aba, confere se a sessão ainda vale
  useEffect(() => {
    if (!sessao.token()) return
    api.eu().then(setUsuario).catch(() => sessao.limpar()).finally(() => setVerificando(false))
  }, [])

  // A API avisa quando a sessão termina (tempo esgotado ou login em outro lugar)
  useEffect(() => {
    const aoEncerrar = (e) => { setUsuario(null); setAvisoSessao(e.detail || 'Sua sessão terminou. Entre novamente.') }
    window.addEventListener('sirf:sessao-encerrada', aoEncerrar)
    return () => window.removeEventListener('sirf:sessao-encerrada', aoEncerrar)
  }, [])

  async function sair() {
    await api.sair().catch(() => {})
    sessao.limpar()
    setUsuario(null)
    navegar('/menu')
  }

  if (verificando) return null

  if (!usuario) {
    return (
      <Login
        aviso={avisoSessao}
        onEntrar={(dados) => {
          sessao.guardar(dados.token)
          setUsuario(dados.usuario)
          setAvisoSessao(null)
        }}
      />
    )
  }

  const partes = caminho.split('/').filter(Boolean)
  let pagina
  let trilha = []
  if (partes[0] === 'pessoas' && partes[1] === 'nova') {
    pagina = <Ficha key="nova" />
    trilha = [['Pessoas', '#/pessoas'], ['Nova pessoa']]
  } else if (partes[0] === 'pessoas' && /^\d+$/.test(partes[1] || '')) {
    pagina = <Ficha key={partes[1]} id={Number(partes[1])} />
    trilha = [['Pessoas', '#/pessoas'], [`Código ${partes[1]}`]]
  } else if (partes[0] === 'pessoas') {
    pagina = <Pesquisa params={params} />
    trilha = [['Pessoas']]
  } else if (partes[0] === 'chat') {
    pagina = <Chat />
    trilha = [['Assistente IA']]
  } else {
    pagina = <Menu usuario={usuario} />
  }

  return (
    <div className="app">
      <header className="topo">
        <a href="#/menu" className="topo__marca">
          <span className="topo__sigla">SIRF</span>
          <span className="topo__cliente">Prefeitura Modelo</span>
        </a>
        <nav className="topo__trilha" aria-label="Você está em">
          <a href="#/menu" className="topo__menu"><IconeGrade width={16} height={16} /> Menu</a>
          {trilha.map(([texto, link]) => (
            <span key={texto} className="topo__passo">
              <span className="topo__barra" aria-hidden="true">/</span>
              {link ? <a href={link}>{texto}</a> : <span aria-current="page">{texto}</span>}
            </span>
          ))}
        </nav>
        <div className="topo__usuario">
          <span className="topo__avatar" aria-hidden="true">{iniciais(usuario.nome)}</span>
          <span className="topo__nome">
            {usuario.nome}
            <small>{usuario.login}</small>
          </span>
          <button type="button" className="botao botao--fantasma" onClick={sair}>
            <IconeSair /> Sair
          </button>
        </div>
      </header>
      <main className="conteudo">{pagina}</main>
    </div>
  )
}
