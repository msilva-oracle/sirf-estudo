// Navegação simples pelo endereço (#/pessoas, #/pessoas/nova, #/pessoas/123),
// sem biblioteca de rotas. O botão Voltar do navegador funciona normalmente.
import { useEffect, useState } from 'react'

function lerRota() {
  const hash = window.location.hash.replace(/^#/, '') || '/menu'
  const [caminho, consulta = ''] = hash.split('?')
  return { caminho, params: new URLSearchParams(consulta) }
}

export function useRota() {
  const [rota, setRota] = useState(lerRota)
  useEffect(() => {
    const aoMudar = () => setRota(lerRota())
    window.addEventListener('hashchange', aoMudar)
    return () => window.removeEventListener('hashchange', aoMudar)
  }, [])
  return rota
}

export function navegar(caminho, params) {
  const consulta = params ? new URLSearchParams(params).toString() : ''
  window.location.hash = consulta ? `${caminho}?${consulta}` : caminho
}

// Troca os parâmetros sem criar nova entrada no histórico (usado pela busca enquanto digita)
export function substituirParams(caminho, params) {
  const consulta = new URLSearchParams(params).toString()
  const hash = `#${caminho}${consulta ? `?${consulta}` : ''}`
  window.history.replaceState(null, '', `${window.location.pathname}${window.location.search}${hash}`)
  sessionStorage.setItem(`sirf:ultima-busca:${caminho}`, hash)
}

// Volta para a última pesquisa feita naquela tela, com os mesmos filtros
export function voltarParaPesquisa(caminho = '/pessoas') {
  window.location.hash = sessionStorage.getItem(`sirf:ultima-busca:${caminho}`) || `#${caminho}`
}
