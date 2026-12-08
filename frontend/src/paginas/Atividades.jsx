// Página RF00160 - Pesquisa de atividades do mobiliário
import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import { navegar, substituirParams } from '../rotas'
import { IconeAlerta, IconeAvancar, IconeBusca, IconeLimpar, IconeMais, IconeVoltar } from '../componentes/Icones'

const TAMANHO = 15
const FILTROS_VAZIOS = { codigo: '', descricao: '', tipo: '', grupo: '' }

function numero(valor, minimo = 2, maximo = minimo) {
  if (valor === null || valor === undefined || valor === '') return ''
  return Number(valor).toLocaleString('pt-BR', { minimumFractionDigits: minimo, maximumFractionDigits: maximo })
}

function filtrosDaUrl(params) {
  return {
    codigo: params.get('codigo') || '',
    descricao: params.get('descricao') || '',
    tipo: params.get('tipo') || '',
    grupo: params.get('grupo') || '',
  }
}

export default function Atividades({ params }) {
  const [filtros, setFiltros] = useState(() => filtrosDaUrl(params))
  const [aplicados, setAplicados] = useState(() => filtrosDaUrl(params))
  const [pagina, setPagina] = useState(Number(params.get('pagina')) || 1)
  const [resultado, setResultado] = useState(null)
  const [grupos, setGrupos] = useState([])
  const [carregando, setCarregando] = useState(true)
  const [erro, setErro] = useState(null)
  const [errosFiltro, setErrosFiltro] = useState({})
  const primeiroCampo = useRef(null)

  useEffect(() => {
    primeiroCampo.current?.focus()
    api.apoioAtividades().then((a) => setGrupos(a.grupos)).catch(() => {})
  }, [])

  useEffect(() => {
    let cancelado = false
    setCarregando(true)
    const naUrl = Object.fromEntries(Object.entries(aplicados).filter(([, v]) => v))
    if (pagina > 1) naUrl.pagina = pagina
    substituirParams('/atividades', naUrl)

    api.buscarAtividades(aplicados, pagina, TAMANHO)
      .then((r) => { if (!cancelado) { setResultado(r); setErro(null); setErrosFiltro({}) } })
      .catch((e) => {
        if (cancelado) return
        setErrosFiltro(e.erros || {})
        setErro(Object.keys(e.erros || {}).length ? null : e.message)
        setResultado(null)
      })
      .finally(() => { if (!cancelado) setCarregando(false) })
    return () => { cancelado = true }
  }, [aplicados, pagina])

  function pesquisar(e) {
    e?.preventDefault()
    setPagina(1)
    setAplicados({ ...filtros })
  }

  function limpar() {
    setFiltros(FILTROS_VAZIOS)
    setPagina(1)
    setAplicados(FILTROS_VAZIOS)
    primeiroCampo.current?.focus()
  }

  const alterar = (campo, mascara) => (e) =>
    setFiltros((f) => ({ ...f, [campo]: mascara ? mascara(e.target.value) : e.target.value }))

  // Os selects filtram na hora, sem precisar clicar em Pesquisar
  const escolher = (campo) => (e) => {
    const novos = { ...filtros, [campo]: e.target.value }
    setFiltros(novos)
    setPagina(1)
    setAplicados(novos)
  }

  const itens = resultado?.itens || []
  const total = resultado?.total || 0
  const inicio = total ? (pagina - 1) * TAMANHO + 1 : 0
  const fim = Math.min(pagina * TAMANHO, total)
  const temFiltro = Object.values(aplicados).some(Boolean)

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">Atividades <span className="codigo-pagina">RF00160</span></h1>
          <p className="pagina__subtitulo">CNAE e atividades municipais usadas no cadastro mobiliário</p>
        </div>
        <div className="pagina__acoes">
          <button type="button" className="botao botao--secundario" onClick={() => navegar('/mobiliario')}>
            <IconeVoltar /> Voltar
          </button>
          <button type="button" className="botao botao--primario" onClick={() => navegar('/atividades/nova')}>
            <IconeMais /> Nova atividade
          </button>
        </div>
      </header>

      <form className="painel filtros" onSubmit={pesquisar} aria-label="Pesquisa">
        <div className="filtros__campos">
          <div className={`campo${errosFiltro.codigo ? ' campo--erro' : ''}`}>
            <label className="campo__rotulo" htmlFor="f-codigo">Código</label>
            <input id="f-codigo" ref={primeiroCampo} className="entrada entrada--numero" inputMode="numeric"
                   value={filtros.codigo} onChange={alterar('codigo', (v) => v.replace(/[^\d.\-/]/g, '').slice(0, 12))}
                   placeholder="Início do código" aria-invalid={errosFiltro.codigo ? true : undefined} />
            {errosFiltro.codigo && <p className="campo__erro" role="alert">{errosFiltro.codigo}</p>}
          </div>
          <div className="campo">
            <label className="campo__rotulo" htmlFor="f-descricao">Descrição</label>
            <input id="f-descricao" className="entrada" value={filtros.descricao} onChange={alterar('descricao')}
                   placeholder="Parte da descrição" />
          </div>
          <div className="campo">
            <label className="campo__rotulo" htmlFor="f-tipo">Tipo</label>
            <select id="f-tipo" className="entrada" value={filtros.tipo} onChange={escolher('tipo')}>
              <option value="">Todos</option>
              <option value="cnae">CNAE</option>
              <option value="municipal">Municipal</option>
            </select>
          </div>
          <div className="campo">
            <label className="campo__rotulo" htmlFor="f-grupo">Grupo</label>
            <select id="f-grupo" className="entrada" value={filtros.grupo} onChange={escolher('grupo')}>
              <option value="">Todos</option>
              {grupos.map((g) => <option key={g.id} value={g.id}>{g.descricao}</option>)}
            </select>
          </div>
        </div>
        <div className="filtros__acoes">
          <button type="button" className="botao botao--fantasma" onClick={limpar}>
            <IconeLimpar /> Limpar pesquisa
          </button>
          <button type="submit" className="botao botao--primario">
            <IconeBusca /> Pesquisar
          </button>
        </div>
      </form>

      {erro && <div className="faixa-erro" role="alert"><IconeAlerta /> {erro}</div>}

      <section className={`painel resultado${carregando ? ' resultado--carregando' : ''}`}
               aria-busy={carregando} aria-label="Relação de atividades">
        <div className="tabela-rolagem">
          <table className="tabela">
            <thead>
              <tr>
                <th scope="col" className="tabela__num">Código</th>
                <th scope="col">Descrição</th>
                <th scope="col">Grupo</th>
                <th scope="col">Serviço</th>
                <th scope="col" className="tabela__num">Alíquota ISS</th>
                <th scope="col" className="tabela__num">Valor ISS</th>
                <th scope="col">Fora do município</th>
              </tr>
            </thead>
            <tbody>
              {itens.map((a) => (
                <tr key={a.id} onClick={() => navegar(`/atividades/${a.id}`)}>
                  <td className="tabela__num">{a.ativ_cod_atividade}</td>
                  <td>
                    <a href={`#/atividades/${a.id}`} className="tabela__nome" onClick={(e) => e.stopPropagation()}>
                      <span>
                        {a.ativ_des_atividade}
                        {a.ativ_num_cnae && <span className="tabela__fantasia">CNAE {a.ativ_num_cnae}</span>}
                      </span>
                    </a>
                  </td>
                  <td className="tabela__discreto">{a.grup_des_grupo || ''}</td>
                  <td className="tabela__discreto">{a.cod_servico || ''}</td>
                  <td className="tabela__num">{a.cara_aliquota !== null ? `${numero(a.cara_aliquota, 2, 4)}%` : ''}</td>
                  <td className="tabela__num">{numero(a.cara_valor)}</td>
                  <td>{a.ativ_perm_fora_munic === 'S' ? <span className="etiqueta">Permite</span> : ''}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>

        {!carregando && !erro && resultado && itens.length === 0 && (
          <div className="vazio">
            <p className="vazio__titulo">{temFiltro ? 'Nenhuma atividade com esses filtros.' : 'Ainda não há atividades cadastradas.'}</p>
            <p>{temFiltro ? 'Confira o que foi digitado ou cadastre a atividade agora.' : 'Cadastre a primeira para começar.'}</p>
            <button type="button" className="botao botao--secundario" onClick={() => navegar('/atividades/nova')}>
              <IconeMais /> Nova atividade
            </button>
          </div>
        )}

        {total > 0 && (
          <footer className="paginacao">
            <span>{inicio.toLocaleString('pt-BR')}–{fim.toLocaleString('pt-BR')} de {total.toLocaleString('pt-BR')}</span>
            <div className="paginacao__botoes">
              <button type="button" className="botao botao--icone" aria-label="Página anterior"
                      disabled={pagina <= 1} onClick={() => setPagina(pagina - 1)}><IconeVoltar /></button>
              <span className="paginacao__atual">Página {pagina} de {resultado.paginas}</span>
              <button type="button" className="botao botao--icone" aria-label="Próxima página"
                      disabled={pagina >= resultado.paginas} onClick={() => setPagina(pagina + 1)}><IconeAvancar /></button>
            </div>
          </footer>
        )}
      </section>
    </div>
  )
}
