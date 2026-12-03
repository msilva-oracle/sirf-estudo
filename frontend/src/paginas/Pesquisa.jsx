// Página RF00016 - Pesquisa de pessoas
import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import { mascaraCnpj, mascaraCpf } from '../documentos'
import { navegar, substituirParams } from '../rotas'
import Documento from '../componentes/Documento'
import {
  IconeAlerta, IconeAvancar, IconeBusca, IconeEmpresa, IconeLimpar, IconeMais, IconePessoa, IconeVoltar,
} from '../componentes/Icones'

const TAMANHO = 15
const FILTROS_VAZIOS = { codigo: '', nome: '', cpf: '', cnpj: '' }

function filtrosDaUrl(params) {
  return {
    codigo: params.get('codigo') || '',
    nome: params.get('nome') || '',
    cpf: params.get('cpf') ? mascaraCpf(params.get('cpf')) : '',
    cnpj: params.get('cnpj') ? mascaraCnpj(params.get('cnpj')) : '',
  }
}

export default function Pesquisa({ params }) {
  const [filtros, setFiltros] = useState(() => filtrosDaUrl(params))
  const [aplicados, setAplicados] = useState(() => filtrosDaUrl(params))
  const [pagina, setPagina] = useState(Number(params.get('pagina')) || 1)
  const [resultado, setResultado] = useState(null)
  const [carregando, setCarregando] = useState(true)
  const [erro, setErro] = useState(null)
  const [errosFiltro, setErrosFiltro] = useState({})
  const primeiroCampo = useRef(null)

  useEffect(() => { primeiroCampo.current?.focus() }, [])

  useEffect(() => {
    let cancelado = false
    setCarregando(true)
    const naUrl = Object.fromEntries(Object.entries(aplicados).filter(([, v]) => v))
    if (pagina > 1) naUrl.pagina = pagina
    substituirParams('/pessoas', naUrl)

    api.buscarPessoas(aplicados, pagina, TAMANHO)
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
    setAplicados({ ...filtros, codigo: filtros.codigo.replace(/\D/g, '') })
  }

  function limpar() {
    setFiltros(FILTROS_VAZIOS)
    setPagina(1)
    setAplicados(FILTROS_VAZIOS)
    primeiroCampo.current?.focus()
  }

  const alterar = (campo, mascara) => (e) =>
    setFiltros((f) => ({ ...f, [campo]: mascara ? mascara(e.target.value) : e.target.value }))

  const itens = resultado?.itens || []
  const total = resultado?.total || 0
  const inicio = total ? (pagina - 1) * TAMANHO + 1 : 0
  const fim = Math.min(pagina * TAMANHO, total)
  const temFiltro = Object.values(aplicados).some(Boolean)

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">Pessoas <span className="codigo-pagina">RF00016</span></h1>
          <p className="pagina__subtitulo">Pessoas físicas e jurídicas cadastradas no município</p>
        </div>
        <div className="pagina__acoes">
          <button type="button" className="botao botao--secundario" onClick={() => navegar('/menu')}>
            <IconeVoltar /> Voltar
          </button>
          <button type="button" className="botao botao--primario" onClick={() => navegar('/pessoas/nova')}>
            <IconeMais /> Nova pessoa
          </button>
        </div>
      </header>

      <form className="painel filtros" onSubmit={pesquisar} aria-label="Pesquisa">
        <div className="filtros__campos">
          <div className={`campo filtros__codigo${errosFiltro.codigo ? ' campo--erro' : ''}`}>
            <label className="campo__rotulo" htmlFor="f-codigo">Código</label>
            <input id="f-codigo" ref={primeiroCampo} className="entrada" inputMode="numeric"
                   value={filtros.codigo} onChange={alterar('codigo', (v) => v.replace(/\D/g, '').slice(0, 10))} />
          </div>
          <div className="campo filtros__nome">
            <label className="campo__rotulo" htmlFor="f-nome">Nome</label>
            <input id="f-nome" className="entrada" value={filtros.nome} onChange={alterar('nome')}
                   placeholder="Parte do nome ou da razão social" />
          </div>
          <div className={`campo filtros__doc${errosFiltro.cpf ? ' campo--erro' : ''}`}>
            <label className="campo__rotulo" htmlFor="f-cpf">CPF</label>
            <input id="f-cpf" className="entrada entrada--doc" inputMode="numeric" value={filtros.cpf}
                   onChange={alterar('cpf', mascaraCpf)} placeholder="000.000.000-00"
                   aria-invalid={errosFiltro.cpf ? true : undefined} />
            {errosFiltro.cpf && <p className="campo__erro" role="alert">{errosFiltro.cpf}</p>}
          </div>
          <div className={`campo filtros__doc${errosFiltro.cnpj ? ' campo--erro' : ''}`}>
            <label className="campo__rotulo" htmlFor="f-cnpj">CNPJ</label>
            <input id="f-cnpj" className="entrada entrada--doc" value={filtros.cnpj} autoCapitalize="characters"
                   onChange={alterar('cnpj', mascaraCnpj)} placeholder="00.000.000/0000-00"
                   aria-invalid={errosFiltro.cnpj ? true : undefined} />
            {errosFiltro.cnpj && <p className="campo__erro" role="alert">{errosFiltro.cnpj}</p>}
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
               aria-busy={carregando} aria-label="Relação de pessoas">
        <div className="tabela-rolagem">
          <table className="tabela">
            <thead>
              <tr>
                <th scope="col" className="tabela__num">Código</th>
                <th scope="col">Nome</th>
                <th scope="col">CPF / CNPJ</th>
                <th scope="col">RG</th>
                <th scope="col">Órgão</th>
                <th scope="col">UF</th>
                <th scope="col">Situação</th>
              </tr>
            </thead>
            <tbody>
              {itens.map((p) => (
                <tr key={p.id} onClick={() => navegar(`/pessoas/${p.id}`)}
                    className={p.sta_ativo === 'S' ? undefined : 'tabela__linha--inativa'}>
                  <td className="tabela__num">{p.id}</td>
                  <td>
                    <a href={`#/pessoas/${p.id}`} className="tabela__nome" onClick={(e) => e.stopPropagation()}>
                      <span className="tabela__tipo" title={p.pess_tip_pessoa === 'F' ? 'Pessoa física' : 'Pessoa jurídica'}>
                        {p.pess_tip_pessoa === 'F' ? <IconePessoa width={16} height={16} /> : <IconeEmpresa width={16} height={16} />}
                      </span>
                      <span>
                        {p.pess_nom_pessoa}
                        {p.pess_nom_fantasia && <span className="tabela__fantasia">{p.pess_nom_fantasia}</span>}
                      </span>
                    </a>
                  </td>
                  <td><Documento valor={p.pess_num_cpf || p.pess_num_cgc} /></td>
                  <td className="tabela__discreto">{p.pess_num_rg || ''}</td>
                  <td className="tabela__discreto">{p.pess_nom_orgao || ''}</td>
                  <td className="tabela__discreto">{p.pess_nom_uf || ''}</td>
                  <td>
                    <span className={`situacao situacao--${p.sta_ativo === 'S' ? 'ativa' : 'inativa'}`}>
                      {p.sta_ativo === 'S' ? 'Ativa' : 'Inativa'}
                    </span>
                    {p.sta_servidor === 'S' && <span className="etiqueta">Servidor</span>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>

        {!carregando && !erro && resultado && itens.length === 0 && (
          <div className="vazio">
            <p className="vazio__titulo">{temFiltro ? 'Nenhuma pessoa com esses filtros.' : 'Ainda não há pessoas cadastradas.'}</p>
            <p>{temFiltro ? 'Confira o que foi digitado ou cadastre a pessoa agora.' : 'Cadastre a primeira para começar.'}</p>
            <button type="button" className="botao botao--secundario" onClick={() => navegar('/pessoas/nova')}>
              <IconeMais /> Nova pessoa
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
