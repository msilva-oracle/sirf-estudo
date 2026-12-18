// Página RF00220 - Atendimento ao contribuinte: pesquisa do cadastro
import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import { formatar, mascaraCnpj, mascaraCpf } from '../documentos'
import { navegar, substituirParams } from '../rotas'
import { IconeAlerta, IconeAvancar, IconeBusca, IconeLimpar, IconeVoltar } from '../componentes/Icones'
import './Atendimento.css'

const TAMANHO = 15
const CAMPOS = ['cadastro', 'nome', 'cpf', 'cnpj', 'exercicio', 'tributo', 'aviso']
const VAZIOS = Object.fromEntries(CAMPOS.map((c) => [c, '']))

const filtrosDaUrl = (params) => Object.fromEntries(CAMPOS.map((c) => [c, params.get(c) || '']))
const soDigitos = (max) => (v) => v.replace(/\D/g, '').slice(0, max)

export default function AtendimentoPesquisa({ params }) {
  const [filtros, setFiltros] = useState(() => filtrosDaUrl(params))
  const [aplicados, setAplicados] = useState(() => filtrosDaUrl(params))
  const [pagina, setPagina] = useState(Number(params.get('pagina')) || 1)
  const [resultado, setResultado] = useState(null)
  const [tributos, setTributos] = useState([])
  const [carregando, setCarregando] = useState(false)
  const [erro, setErro] = useState(null)
  const [errosFiltro, setErrosFiltro] = useState({})
  const primeiroCampo = useRef(null)
  const clicouPesquisar = useRef(false)

  const temFiltro = Object.values(aplicados).some(Boolean)

  useEffect(() => {
    primeiroCampo.current?.focus()
    api.atendimentoTributos().then(setTributos).catch(() => {})
  }, [])

  // No APEX a página abre vazia: só pesquisa depois que algum filtro é informado
  useEffect(() => {
    const naUrl = Object.fromEntries(Object.entries(aplicados).filter(([, v]) => v))
    if (pagina > 1) naUrl.pagina = pagina
    substituirParams('/atendimento', naUrl)
    if (!temFiltro) { setResultado(null); setErro(null); setErrosFiltro({}); return undefined }

    let cancelado = false
    setCarregando(true)
    api.atendimentoBuscar(aplicados, pagina, TAMANHO)
      .then((r) => {
        if (cancelado) return
        setResultado(r); setErro(null); setErrosFiltro({})
        // Achou um só ao clicar em Pesquisar: vai direto para os débitos.
        // (Só no clique: ao voltar do débito para cá, a lista continua aparecendo.)
        if (clicouPesquisar.current && r.total === 1) navegar(`/atendimento/${r.itens[0].cuni_id}`)
        clicouPesquisar.current = false
      })
      .catch((e) => {
        if (cancelado) return
        const erros = e.erros || {}
        setErrosFiltro(erros)
        setErro(Object.keys(erros).some((c) => CAMPOS.includes(c)) ? null : e.message)
        setResultado(null)
      })
      .finally(() => { if (!cancelado) setCarregando(false) })
    return () => { cancelado = true }
  }, [aplicados, pagina, temFiltro])

  function pesquisar(e) {
    e?.preventDefault()
    clicouPesquisar.current = true
    setPagina(1)
    setAplicados({ ...filtros })
  }

  function limpar() {
    setFiltros(VAZIOS)
    setPagina(1)
    setAplicados(VAZIOS)
    primeiroCampo.current?.focus()
  }

  const alterar = (campo, mascara) => (e) =>
    setFiltros((f) => ({ ...f, [campo]: mascara ? mascara(e.target.value) : e.target.value }))

  function campo(id, rotulo, props, mascara) {
    const erroCampo = errosFiltro[id]
    return (
      <div className={`campo${erroCampo ? ' campo--erro' : ''}`}>
        <label className="campo__rotulo" htmlFor={`f-${id}`}>{rotulo}</label>
        <input id={`f-${id}`} className="entrada" value={filtros[id]} onChange={alterar(id, mascara)}
               aria-invalid={erroCampo ? true : undefined} {...props} />
        {erroCampo && <p className="campo__erro" role="alert">{erroCampo}</p>}
      </div>
    )
  }

  const itens = resultado?.itens || []
  const total = resultado?.total || 0
  const inicio = total ? (pagina - 1) * TAMANHO + 1 : 0
  const fim = Math.min(pagina * TAMANHO, total)

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">Atendimento ao contribuinte <span className="codigo-pagina">RF00220</span></h1>
          <p className="pagina__subtitulo">Encontre o contribuinte para consultar os débitos e emitir o extrato</p>
        </div>
        <div className="pagina__acoes">
          <button type="button" className="botao botao--secundario" onClick={() => navegar('/menu')}>
            <IconeVoltar /> Menu
          </button>
        </div>
      </header>

      <form className="painel filtros atend-form" onSubmit={pesquisar} aria-label="Pesquisa">
        <div className="atend-filtros">
          <fieldset className="atend-filtros__grupo">
            <legend>Contribuinte</legend>
            {campo('cadastro', 'Inscrição', { ref: primeiroCampo, inputMode: 'numeric', className: 'entrada entrada--numero', placeholder: 'ou nº do cadastro' }, soDigitos(15))}
            {campo('nome', 'Nome ou nome fantasia', { placeholder: 'Pelo menos 3 letras' })}
            {campo('cpf', 'CPF', { inputMode: 'numeric', className: 'entrada entrada--doc' }, mascaraCpf)}
            {campo('cnpj', 'CNPJ', { className: 'entrada entrada--doc', style: { textTransform: 'uppercase' } }, mascaraCnpj)}
          </fieldset>
          <fieldset className="atend-filtros__grupo">
            <legend>Pelo aviso (carnê)</legend>
            {campo('exercicio', 'Exercício', { inputMode: 'numeric', className: 'entrada entrada--numero' }, soDigitos(4))}
            <div className={`campo${errosFiltro.tributo ? ' campo--erro' : ''}`}>
              <label className="campo__rotulo" htmlFor="f-tributo">Tributo</label>
              <select id="f-tributo" className="entrada" value={filtros.tributo} onChange={alterar('tributo')}>
                <option value="">Todos</option>
                {tributos.map((t) => <option key={t.id} value={t.id}>{t.descricao}</option>)}
              </select>
              {errosFiltro.tributo && <p className="campo__erro" role="alert">{errosFiltro.tributo}</p>}
            </div>
            {campo('aviso', 'Nº do aviso', { inputMode: 'numeric', className: 'entrada entrada--numero' }, soDigitos(10))}
          </fieldset>
        </div>
        <div className="filtros__acoes">
          <button type="button" className="botao botao--fantasma" onClick={limpar}>
            <IconeLimpar /> Limpar
          </button>
          <button type="submit" className="botao botao--primario">
            <IconeBusca /> Pesquisar
          </button>
        </div>
      </form>

      {erro && <div className="faixa-erro" role="alert"><IconeAlerta /> {erro}</div>}

      {!temFiltro && !erro && (
        <div className="painel vazio">
          <p className="vazio__titulo">Informe um dos filtros para começar.</p>
          <p>Cadastro, nome, CPF ou CNPJ do contribuinte. Ou exercício, tributo e número do aviso que ele trouxe no carnê.</p>
        </div>
      )}

      {temFiltro && (resultado || carregando) && (
        <section className={`painel resultado${carregando ? ' resultado--carregando' : ''}`}
                 aria-busy={carregando} aria-label="Contribuintes encontrados">
          <div className="tabela-rolagem">
            <table className="tabela">
              <thead>
                <tr>
                  <th scope="col" className="tabela__num">Inscrição</th>
                  <th scope="col">Contribuinte</th>
                  <th scope="col">Cadastro</th>
                  <th scope="col">CPF / CNPJ</th>
                  <th scope="col">Situação</th>
                </tr>
              </thead>
              <tbody>
                {itens.map((c) => (
                  <tr key={c.cuni_id} onClick={() => navegar(`/atendimento/${c.cuni_id}`)}
                      className={c.situacao !== 'ATIVA' ? 'tabela__linha--inativa' : undefined}>
                    <td className="tabela__num">{c.inscricao}</td>
                    <td>
                      <a href={`#/atendimento/${c.cuni_id}`} className="tabela__nome" onClick={(e) => e.stopPropagation()}>
                        <span>
                          {c.nome || '(sem nome)'}
                          {c.fantasia && c.fantasia !== c.nome && <span className="tabela__fantasia">{c.fantasia}</span>}
                        </span>
                      </a>
                      {c.ressalvas && <span className="atend-ressalva"><IconeAlerta width={14} height={14} /> {c.ressalvas}</span>}
                    </td>
                    <td className="tabela__discreto">{c.tipo} · nº {c.cuni_id}</td>
                    <td className="tabela__discreto doc">{formatar(c.cnpj || c.cpf) || '-'}</td>
                    <td>
                      <span className={`situacao situacao--${c.situacao === 'ATIVA' ? 'ativa' : 'inativa'}`}>
                        {c.situacao === 'ATIVA' ? 'Ativa' : 'Encerrada'}
                      </span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {!carregando && resultado && itens.length === 0 && (
            <div className="vazio">
              <p className="vazio__titulo">Nenhum contribuinte com esses filtros.</p>
              <p>Confira o que foi digitado. Pelo aviso, informe exercício, tributo e número juntos.</p>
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
      )}
    </div>
  )
}
