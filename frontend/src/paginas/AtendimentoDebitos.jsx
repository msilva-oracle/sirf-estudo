// Página RF00221 - Débitos do contribuinte (resumo financeiro por lançamento)
import { Fragment, useEffect, useMemo, useState } from 'react'
import { api } from '../api'
import { formatar } from '../documentos'
import { substituirParams, voltarParaPesquisa } from '../rotas'
import { IconeAlerta, IconeAvancar, IconeDocumento, IconeVoltar } from '../componentes/Icones'
import './Atendimento.css'

const VALORES = [
  ['vlr_parcela', 'Principal'], ['vlr_correcao', 'Correção'], ['vlr_multa', 'Multa'],
  ['vlr_juros', 'Juros'], ['vlr_honorarios', 'Honorários'], ['vlr_total', 'Total'],
]

export const moeda = (v) => Number(v || 0).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
export const dataBR = (iso) => (iso ? iso.slice(0, 10).split('-').reverse().join('/') : '')
const hojeIso = () => {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

// Cor da etiqueta de situação do lançamento
const TOM = {
  'A vencer': 'neutro', Vencido: 'alerta', 'Dívida ativa': 'perigo', 'Execução fiscal': 'perigo', Suspenso: 'violeta',
}

export default function AtendimentoDebitos({ cuniId, params }) {
  const [data, setData] = useState(params.get('data') || hojeIso())
  const [dataAplicada, setDataAplicada] = useState(params.get('data') || hojeIso())
  const [debitos, setDebitos] = useState(null)
  const [carregando, setCarregando] = useState(true)
  const [erro, setErro] = useState(null)
  const [erroData, setErroData] = useState(null)
  const [abertos, setAbertos] = useState(() => new Set())
  const [selecionadas, setSelecionadas] = useState(() => new Set())
  const [gerando, setGerando] = useState(null)

  useEffect(() => {
    let cancelado = false
    setCarregando(true)
    substituirParams(`/atendimento/${cuniId}`, dataAplicada === hojeIso() ? {} : { data: dataAplicada })
    api.atendimentoDebitos(cuniId, dataAplicada)
      .then((r) => {
        if (cancelado) return
        setDebitos(r); setErro(null); setErroData(null)
        setSelecionadas(new Set()) // valores mudaram: a seleção anterior não vale mais
      })
      .catch((e) => {
        if (cancelado) return
        if (e.erros?.data) setErroData(e.erros.data)
        setErro(e.message)
      })
      .finally(() => { if (!cancelado) setCarregando(false) })
    return () => { cancelado = true }
  }, [cuniId, dataAplicada])

  const lancamentos = debitos?.lancamentos || []
  const todasParcelas = useMemo(() => lancamentos.flatMap((l) => l.parcelas), [lancamentos])

  const totalSelecionado = useMemo(
    () => todasParcelas.filter((p) => selecionadas.has(p.id)).reduce((s, p) => s + Number(p.vlr_total), 0),
    [todasParcelas, selecionadas],
  )

  function recalcular(e) {
    e.preventDefault()
    if (!data) { setErroData('Informe a data de cálculo.'); return }
    setDataAplicada(data)
  }

  const alternarAberto = (chave) => setAbertos((a) => {
    const n = new Set(a)
    if (n.has(chave)) n.delete(chave); else n.add(chave)
    return n
  })

  const alternarParcelas = (ids, marcar) => setSelecionadas((s) => {
    const n = new Set(s)
    ids.forEach((id) => (marcar ? n.add(id) : n.delete(id)))
    return n
  })

  async function extrato(soSelecionadas) {
    setGerando(soSelecionadas ? 'sel' : 'todas')
    setErro(null)
    try {
      await api.atendimentoExtrato(cuniId, dataAplicada, soSelecionadas ? [...selecionadas] : null)
    } catch (e) {
      setErro(e.message)
    } finally {
      setGerando(null)
    }
  }

  const cad = debitos?.cadastro
  const resumo = debitos?.resumo

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div className="ficha__identidade">
          <p className="ficha__sobre">
            <span>{cad?.tipo || 'Cadastro'}</span>
            <span className="ficha__codigo">Inscrição {cad?.inscricao || '…'}</span>
            <span className="ficha__codigo">Cadastro nº {cuniId}</span>
            <span className="codigo-pagina">RF00221</span>
          </p>
          <h1 className="ficha__nome">{cad ? cad.nome || '(sem nome)' : 'Carregando…'}</h1>
          {cad && (
            <p className="ficha__sobre">
              {formatar(cad.cnpj || cad.cpf) && <span className="doc">{cad.cnpj ? 'CNPJ' : 'CPF'} {formatar(cad.cnpj || cad.cpf)}</span>}
              {cad.fantasia && cad.fantasia !== cad.nome && <span className="ficha__codigo">{cad.fantasia}</span>}
              <span className={`situacao situacao--${cad.situacao === 'ATIVA' ? 'ativa' : 'inativa'}`}>
                {cad.situacao === 'ATIVA' ? 'Ativa' : 'Encerrada'}
              </span>
            </p>
          )}
          {cad?.ressalvas && <p className="atend-ressalva atend-ressalva--grande"><IconeAlerta width={16} height={16} /> {cad.ressalvas}</p>}
        </div>
        <div className="pagina__acoes">
          <button type="button" className="botao botao--secundario" onClick={() => voltarParaPesquisa('/atendimento')}>
            <IconeVoltar /> Pesquisa
          </button>
        </div>
      </header>

      <form className="painel atend-barra" onSubmit={recalcular}>
        <div className={`campo${erroData ? ' campo--erro' : ''}`}>
          <label className="campo__rotulo" htmlFor="f-data">Valores calculados para</label>
          <div className="atend-barra__data">
            <input id="f-data" type="date" className="entrada" value={data} min="2000-01-01" max="2099-12-31"
                   onChange={(e) => setData(e.target.value)} aria-invalid={erroData ? true : undefined} />
            <button type="submit" className="botao botao--secundario" disabled={carregando}>Recalcular</button>
          </div>
          {erroData && <p className="campo__erro" role="alert">{erroData}</p>}
        </div>
        <div className="atend-barra__acoes">
          <button type="button" className="botao botao--secundario"
                  disabled={!todasParcelas.length || Boolean(gerando)} onClick={() => extrato(false)}>
            <IconeDocumento /> {gerando === 'todas' ? 'Gerando…' : 'Extrato completo (PDF)'}
          </button>
          <button type="button" className="botao botao--primario"
                  disabled={!selecionadas.size || Boolean(gerando)} onClick={() => extrato(true)}>
            <IconeDocumento /> {gerando === 'sel' ? 'Gerando…' : `Extrato das selecionadas${selecionadas.size ? ` (${selecionadas.size})` : ''}`}
          </button>
        </div>
      </form>

      {erro && !erroData && <div className="faixa-erro" role="alert"><IconeAlerta /> {erro}</div>}

      {resumo && (
        <section className="atend-resumo" aria-label="Resumo">
          <div className="atend-cartao">
            <span className="atend-cartao__rotulo">Total em aberto</span>
            <strong className="atend-cartao__valor">R$ {moeda(resumo.total)}</strong>
            <span className="atend-cartao__meta">{resumo.qtd_parcelas} parcelas em {resumo.qtd_lancamentos} lançamentos</span>
          </div>
          <div className="atend-cartao atend-cartao--alerta">
            <span className="atend-cartao__rotulo">Vencido</span>
            <strong className="atend-cartao__valor">R$ {moeda(resumo.vencido)}</strong>
            <span className="atend-cartao__meta">{resumo.qtd_vencidas} parcelas vencidas</span>
          </div>
          <div className="atend-cartao">
            <span className="atend-cartao__rotulo">A vencer</span>
            <strong className="atend-cartao__valor">R$ {moeda(resumo.a_vencer)}</strong>
            <span className="atend-cartao__meta">sem acréscimos até o vencimento</span>
          </div>
          <div className={`atend-cartao atend-cartao--selecao${selecionadas.size ? ' atend-cartao--ativo' : ''}`}>
            <span className="atend-cartao__rotulo">Selecionado</span>
            <strong className="atend-cartao__valor">R$ {moeda(totalSelecionado)}</strong>
            <span className="atend-cartao__meta">
              {selecionadas.size ? (
                <button type="button" className="atend-link" onClick={() => setSelecionadas(new Set())}>
                  {selecionadas.size} parcela{selecionadas.size > 1 ? 's' : ''} · limpar
                </button>
              ) : 'marque as parcelas na lista'}
            </span>
          </div>
        </section>
      )}

      <section className={`painel resultado${carregando ? ' resultado--carregando' : ''}`} aria-busy={carregando}
               aria-label="Lançamentos em aberto">
        {debitos && lancamentos.length === 0 && (
          <div className="vazio">
            <p className="vazio__titulo">Nenhum débito em aberto nesta data.</p>
            <p>Todas as parcelas estão pagas, canceladas ou fora do atendimento.</p>
          </div>
        )}
        {lancamentos.length > 0 && (
          <div className="tabela-rolagem">
            <table className="tabela atend-tabela">
              <thead>
                <tr>
                  <th scope="col" className="atend-tabela__marca">
                    <input type="checkbox" aria-label="Selecionar todas as parcelas"
                           checked={selecionadas.size === todasParcelas.length}
                           ref={(el) => { if (el) el.indeterminate = selecionadas.size > 0 && selecionadas.size < todasParcelas.length }}
                           onChange={(e) => alternarParcelas(todasParcelas.map((p) => p.id), e.target.checked)} />
                  </th>
                  <th scope="col" className="tabela__num">Exercício</th>
                  <th scope="col">Tributo</th>
                  <th scope="col" className="tabela__num">Aviso</th>
                  <th scope="col">Situação</th>
                  {VALORES.map(([c, r]) => <th key={c} scope="col" className="tabela__num">{r}</th>)}
                  <th scope="col"><span className="visualmente-oculto">Detalhe</span></th>
                </tr>
              </thead>
              <tbody>
                {lancamentos.map((l) => {
                  const chave = `${l.exercicio}-${l.titr_id}-${l.aviso}`
                  const aberto = abertos.has(chave)
                  const ids = l.parcelas.map((p) => p.id)
                  const marcadas = ids.filter((id) => selecionadas.has(id)).length
                  return (
                    <Fragment key={chave}>
                      <tr className={`atend-lanc${aberto ? ' atend-lanc--aberto' : ''}`} onClick={() => alternarAberto(chave)}>
                        <td className="atend-tabela__marca" onClick={(e) => e.stopPropagation()}>
                          <input type="checkbox" aria-label={`Selecionar parcelas de ${l.tributo} ${l.exercicio}`}
                                 checked={marcadas === ids.length}
                                 ref={(el) => { if (el) el.indeterminate = marcadas > 0 && marcadas < ids.length }}
                                 onChange={(e) => alternarParcelas(ids, e.target.checked)} />
                        </td>
                        <td className="tabela__num">{l.exercicio}</td>
                        <td>
                          <button type="button" className="atend-expandir" aria-expanded={aberto}
                                  onClick={(e) => { e.stopPropagation(); alternarAberto(chave) }}>
                            <IconeAvancar width={14} height={14} className="atend-expandir__seta" />
                            <span>
                              {l.tributo}
                              <span className="tabela__fantasia">
                                {l.qtd_parcelas} parcela{l.qtd_parcelas > 1 ? 's' : ''}
                                {l.acordo_numero ? ` · acordo nº ${l.acordo_numero}` : ''}
                                {l.cda ? ` · CDA ${l.cda}` : ''}
                              </span>
                            </span>
                          </button>
                        </td>
                        <td className="tabela__num">{l.aviso}</td>
                        <td><span className={`atend-etiqueta atend-etiqueta--${TOM[l.situacao] || 'neutro'}`}>{l.situacao}</span></td>
                        {VALORES.map(([c]) => (
                          <td key={c} className={`tabela__num${c === 'vlr_total' ? ' atend-total' : ''}`}>{moeda(l[c])}</td>
                        ))}
                        <td onClick={(e) => e.stopPropagation()}>
                          {l.lanc_id && (
                            <a className="atend-link" href={`#/atendimento/lancamentos/${l.lanc_id}`}>Detalhe</a>
                          )}
                        </td>
                      </tr>
                      {aberto && l.parcelas.map((p) => (
                        <tr key={p.id} className="atend-parcela" onClick={() => alternarParcelas([p.id], !selecionadas.has(p.id))}>
                          <td className="atend-tabela__marca">
                            <input type="checkbox" aria-label={`Parcela ${p.num_parcela}`} checked={selecionadas.has(p.id)}
                                   onClick={(e) => e.stopPropagation()}
                                   onChange={(e) => alternarParcelas([p.id], e.target.checked)} />
                          </td>
                          <td />
                          <td className="atend-parcela__desc">
                            Parcela {p.num_parcela === 0 ? 'única' : p.num_parcela} · vence {dataBR(p.dat_vencimento)}
                            {p.situacao && p.situacao !== 'Parcela em Aberto' && <span className="tabela__fantasia">{p.situacao}</span>}
                          </td>
                          <td />
                          <td>
                            {p.suspensa ? <span className="atend-etiqueta atend-etiqueta--violeta">Suspensa</span>
                              : p.vencida ? <span className="atend-etiqueta atend-etiqueta--alerta">Vencida</span>
                                : <span className="atend-etiqueta atend-etiqueta--neutro">A vencer</span>}
                          </td>
                          {VALORES.map(([c]) => <td key={c} className="tabela__num">{moeda(p[c])}</td>)}
                          <td />
                        </tr>
                      ))}
                    </Fragment>
                  )
                })}
              </tbody>
              <tfoot>
                <tr>
                  <th scope="row" colSpan={5} className="atend-tabela__rotulo">Total em aberto</th>
                  {VALORES.map(([c]) => (
                    <td key={c} className="tabela__num atend-total">
                      {moeda(lancamentos.reduce((s, l) => s + Number(l[c]), 0))}
                    </td>
                  ))}
                  <td />
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>
      <p className="atend-nota">
        Correção, multa e juros calculados para {dataBR(dataAplicada)}. Clique no lançamento para ver as parcelas.
      </p>
    </div>
  )
}
