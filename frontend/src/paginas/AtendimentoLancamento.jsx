// Página RF00115 - Detalhe do lançamento (parcelas, rubricas, pagamentos e origens do acordo)
import { useEffect, useState } from 'react'
import { api } from '../api'
import { formatar } from '../documentos'
import { navegar } from '../rotas'
import { IconeAlerta, IconeVoltar } from '../componentes/Icones'
import { dataBR, moeda } from './AtendimentoDebitos'
import './Atendimento.css'

// Status da parcela no SIRF: A aberta, P paga, C cancelada
const STATUS = {
  A: ['Em aberto', 'alerta'], P: ['Paga', 'ok'], C: ['Cancelada', 'neutro'],
}

export default function AtendimentoLancamento({ lancId }) {
  const [lanc, setLanc] = useState(null)
  const [erro, setErro] = useState(null)

  useEffect(() => {
    let cancelado = false
    setLanc(null)
    api.atendimentoLancamento(lancId)
      .then((r) => { if (!cancelado) { setLanc(r); setErro(null) } })
      .catch((e) => { if (!cancelado) setErro(e.message) })
    return () => { cancelado = true }
  }, [lancId])

  const voltar = () => (lanc ? navegar(`/atendimento/${lanc.cuni_id}`) : window.history.back())

  if (erro) {
    return (
      <div className="pagina">
        <div className="faixa-erro" role="alert"><IconeAlerta /> {erro}</div>
        <div><button type="button" className="botao botao--secundario" onClick={voltar}><IconeVoltar /> Voltar</button></div>
      </div>
    )
  }
  if (!lanc) return <div className="pagina"><p className="atend-nota">Carregando lançamento…</p></div>

  const cad = lanc.cadastro
  const totalRubricas = lanc.rubricas.reduce((s, r) => s + Number(r.valor), 0)

  return (
    <div className="pagina">
      <header className="pagina__topo">
        <div className="ficha__identidade">
          <p className="ficha__sobre">
            <span>Lançamento</span>
            <span className="ficha__codigo">nº interno {lanc.lanc_id}</span>
            <span className="codigo-pagina">RF00115</span>
          </p>
          <h1 className="ficha__nome">
            {lanc.tributo} {lanc.exercicio} · aviso {lanc.aviso}
          </h1>
          {cad && (
            <p className="ficha__sobre">
              <span>{cad.nome}</span>
              <span className="ficha__codigo">Inscrição {cad.inscricao}</span>
              {formatar(cad.cnpj || cad.cpf) && <span className="ficha__codigo doc">{formatar(cad.cnpj || cad.cpf)}</span>}
            </p>
          )}
        </div>
        <div className="pagina__acoes">
          <button type="button" className="botao botao--secundario" onClick={voltar}>
            <IconeVoltar /> Débitos do contribuinte
          </button>
        </div>
      </header>

      <div className="ficha">
        <section className="secao">
          <dl className="atend-dados">
            <div><dt>Data do lançamento</dt><dd>{dataBR(lanc.dat_lancamento)}</dd></div>
            <div><dt>Valor lançado</dt><dd>R$ {moeda(lanc.vlr_lancamento)}</dd></div>
            <div><dt>Parcelas</dt><dd>{lanc.tot_parcelas}</dd></div>
            {lanc.acordo_numero && <div><dt>Acordo (parcelamento)</dt><dd>nº {lanc.acordo_numero}</dd></div>}
          </dl>
        </section>

        <section className="secao">
          <h2 className="secao__titulo">Composição (rubricas)</h2>
          {lanc.rubricas.length === 0 ? <p className="secao__vazio">Sem rubricas registradas.</p> : (
            <table className="tabela atend-tabela atend-tabela--fixa">
              <thead><tr><th scope="col" className="tabela__num">Código</th><th scope="col">Rubrica</th><th scope="col" className="tabela__num">Valor</th></tr></thead>
              <tbody>
                {lanc.rubricas.map((r) => (
                  <tr key={r.codigo}><td className="tabela__num">{r.codigo}</td><td>{r.descricao}</td><td className="tabela__num">{moeda(r.valor)}</td></tr>
                ))}
              </tbody>
              <tfoot><tr><th scope="row" colSpan={2} className="atend-tabela__rotulo">Total</th><td className="tabela__num atend-total">{moeda(totalRubricas)}</td></tr></tfoot>
            </table>
          )}
        </section>

        <section className="secao">
          <h2 className="secao__titulo">Parcelas</h2>
          <div className="tabela-rolagem">
            <table className="tabela atend-tabela atend-tabela--fixa">
              <thead>
                <tr>
                  <th scope="col" className="tabela__num">Parcela</th>
                  <th scope="col">Vencimento</th>
                  <th scope="col" className="tabela__num">Valor original</th>
                  <th scope="col" className="tabela__num">Valor atual</th>
                  <th scope="col">Situação</th>
                  <th scope="col">Fase / cobrança</th>
                  <th scope="col">Pagamento</th>
                </tr>
              </thead>
              <tbody>
                {lanc.parcelas.map((p) => {
                  const [rotulo, tom] = STATUS[p.status] || [p.situacao, 'neutro']
                  const cobranca = [p.cda && `CDA ${p.cda}`, p.processo_judicial && `Processo ${p.processo_judicial}`, p.protesto && `Protesto ${p.protesto}`].filter(Boolean)
                  return (
                    <tr key={p.id} className="atend-linha-fixa">
                      <td className="tabela__num">{p.cota_unica ? 'Única' : p.num_parcela}</td>
                      <td>{dataBR(p.dat_vencimento)}</td>
                      <td className="tabela__num">{moeda(p.vlr_parcela_original)}</td>
                      <td className="tabela__num">{moeda(p.vlr_parcela)}</td>
                      <td>
                        <span className={`atend-etiqueta atend-etiqueta--${tom}`}>{rotulo}</span>
                        {!STATUS[p.status] && p.situacao !== rotulo && <span className="tabela__fantasia">{p.situacao}</span>}
                      </td>
                      <td className="tabela__discreto">
                        {p.fase}
                        {cobranca.map((c) => <span key={c} className="tabela__fantasia">{c}</span>)}
                        {p.acordo_lanc_id && p.acordo_lanc_id !== lanc.lanc_id && (
                          <a className="atend-link tabela__fantasia" href={`#/atendimento/lancamentos/${p.acordo_lanc_id}`}>
                            Parcelada no acordo {p.acordo_destino ? `nº ${p.acordo_destino}` : ''}
                          </a>
                        )}
                      </td>
                      <td className="tabela__discreto">
                        {p.data_pagto ? `${dataBR(p.data_pagto)} · R$ ${moeda(p.vlr_pagamento)}` : ''}
                        {p.nosso_numero && <span className="tabela__fantasia">Nosso nº {p.nosso_numero}</span>}
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        </section>

        <section className="secao">
          <h2 className="secao__titulo">Pagamentos</h2>
          {lanc.pagamentos.length === 0 ? <p className="secao__vazio">Nenhum pagamento registrado para este lançamento.</p> : (
            <table className="tabela atend-tabela atend-tabela--fixa">
              <thead><tr><th scope="col" className="tabela__num">Parcela</th><th scope="col">Data</th><th scope="col" className="tabela__num">Valor pago</th><th scope="col" className="tabela__num">Guia (BDAM)</th></tr></thead>
              <tbody>
                {lanc.pagamentos.map((p) => (
                  <tr key={`${p.num_parcela}-${p.bdam_numero}`} className="atend-linha-fixa">
                    <td className="tabela__num">{p.num_parcela}</td><td>{dataBR(p.data_pagto)}</td>
                    <td className="tabela__num">{moeda(p.vlr_pagamento)}</td><td className="tabela__num">{p.bdam_numero || ''}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>

        {lanc.origens.length > 0 && (
          <section className="secao">
            <h2 className="secao__titulo">Débitos que entraram neste acordo</h2>
            <p className="secao__meta">Parcelas de origem, com o valor que tinham quando o acordo foi feito.</p>
            <table className="tabela atend-tabela">
              <thead><tr><th scope="col" className="tabela__num">Exercício</th><th scope="col">Tributo</th><th scope="col" className="tabela__num">Aviso</th><th scope="col" className="tabela__num">Parcela</th><th scope="col" className="tabela__num">Valor</th></tr></thead>
              <tbody>
                {lanc.origens.map((o) => (
                  <tr key={`${o.exercicio}-${o.tributo}-${o.aviso}-${o.num_parcela}`}
                      onClick={() => o.lanc_id && navegar(`/atendimento/lancamentos/${o.lanc_id}`)}>
                    <td className="tabela__num">{o.exercicio}</td><td>{o.tributo}</td>
                    <td className="tabela__num">{o.aviso}</td><td className="tabela__num">{o.num_parcela}</td>
                    <td className="tabela__num">{moeda(o.vlr_parcela)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        )}
      </div>
    </div>
  )
}
