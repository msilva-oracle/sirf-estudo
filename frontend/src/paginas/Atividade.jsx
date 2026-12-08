// Página RF00161 - Ficha da atividade (inclusão, alteração e exclusão)
import { useEffect, useMemo, useRef, useState } from 'react'
import { api } from '../api'
import { navegar, voltarParaPesquisa } from '../rotas'
import Campo from '../componentes/Campo'
import Confirmacao from '../componentes/Confirmacao'
import Historico from '../componentes/Historico'
import { useAvisar } from '../componentes/Avisos'
import { IconeAlerta, IconeLoja, IconeVoltar } from '../componentes/Icones'

const ATIVIDADE_TRANSPORTE = '4923001'
const DECIMAIS = ['cara_aliquota', 'cara_valor', 'taxa_transporte']

const VAZIO = {
  ativ_cod_atividade: '', ativ_des_atividade: '', grat_id: '', cod_servico: '', ativ_perm_fora_munic: 'N',
  cara_aliquota: '', cara_valor: '', cara_sta_classificacao: '', cara_sta_incidencia: '', taxa_transporte: '',
}

const ROTULOS = {
  ativ_cod_atividade: 'Código', ativ_des_atividade: 'Descrição', grat_id: 'Grupo', svtb_id: 'Serviço',
  ativ_perm_fora_munic: 'Permite tributação fora', cara_aliquota: 'Alíquota ISS', cara_valor: 'Valor ISS',
  cara_sta_classificacao: 'Classificação', cara_sta_incidencia: 'Incidência', taxa_transporte: 'Valor transporte',
}

// 1234.5 -> "1234,50"; "1.234,50" -> "1234.50"
const paraTela = (v, casas) => (v === null || v === undefined || v === '' ? ''
  : Number(v).toFixed(casas).replace('.', ','))
const paraNumero = (texto) => texto.replace(/\./g, '').replace(',', '.')
const mascaraDecimal = (v) => v.replace(/[^\d,]/g, '').replace(/,(?=.*,)/g, '').slice(0, 18)

function paraFormulario(a) {
  const f = { ...VAZIO }
  for (const campo of Object.keys(VAZIO)) {
    const valor = a[campo]
    f[campo] = valor === null || valor === undefined ? '' : String(valor)
  }
  // Alíquota tem até 4 casas no banco: mostra todas as que existem, para não arredondar ao salvar
  f.cara_aliquota = a.cara_aliquota === null || a.cara_aliquota === undefined ? '' : String(Number(a.cara_aliquota)).replace('.', ',')
  f.cara_valor = paraTela(a.cara_valor, 2)
  f.taxa_transporte = paraTela(a.taxa_transporte, 2)
  return f
}

function paraApi(f) {
  const d = {}
  for (const [campo, valor] of Object.entries(f)) {
    const v = typeof valor === 'string' ? valor.trim() : valor
    d[campo] = v === '' ? null : v
  }
  for (const campo of DECIMAIS) if (d[campo] !== null) d[campo] = paraNumero(d[campo])
  d.grat_id = d.grat_id === null ? null : Number(d.grat_id)
  return d
}

function dataHora(iso) {
  return iso ? new Date(iso).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }) : ''
}

export default function Atividade({ id }) {
  const nova = !id
  const avisar = useAvisar()
  const [atividade, setAtividade] = useState(null)
  const [apoio, setApoio] = useState({ grupos: [], servicos: [], classificacoes: [], incidencias: [] })
  const [form, setForm] = useState(VAZIO)
  const [original, setOriginal] = useState(VAZIO)
  const [erros, setErros] = useState({})
  const [erroGeral, setErroGeral] = useState(null)
  const [carregando, setCarregando] = useState(true)
  const [salvando, setSalvando] = useState(false)
  const [dialogo, setDialogo] = useState(null)        // 'excluir' | 'descartar'
  const [versao, setVersao] = useState(0)
  const formRef = useRef(null)

  useEffect(() => {
    const pedidos = [api.apoioAtividades().then(setApoio)]
    if (!nova) {
      pedidos.push(api.obterAtividade(id).then((a) => {
        setAtividade(a); const f = paraFormulario(a); setForm(f); setOriginal(f)
      }))
    }
    Promise.all(pedidos).catch((e) => setErroGeral(e.message)).finally(() => setCarregando(false))
  }, [id, nova])

  const alterado = useMemo(() => JSON.stringify(form) !== JSON.stringify(original), [form, original])

  useEffect(() => {
    if (!alterado) return
    const aoSair = (e) => { e.preventDefault(); e.returnValue = '' }
    window.addEventListener('beforeunload', aoSair)
    return () => window.removeEventListener('beforeunload', aoSair)
  }, [alterado])

  const transporte = form.ativ_cod_atividade.replace(/\D/g, '') === ATIVIDADE_TRANSPORTE
  const servicoEscolhido = apoio.servicos.find((s) => s.codigo === form.cod_servico.trim())

  function mudar(campo, transformar) {
    return (e) => {
      const valor = transformar ? transformar(e.target.value) : e.target.value
      setForm((f) => ({ ...f, [campo]: valor }))
      if (erros[campo]) setErros((er) => { const { [campo]: _, ...resto } = er; return resto })
    }
  }

  function focarPrimeiroErro() {
    requestAnimationFrame(() => formRef.current?.querySelector('[aria-invalid="true"]')?.focus())
  }

  async function salvar(e) {
    e.preventDefault()
    const local = {}
    if (!form.ativ_des_atividade.trim()) local.ativ_des_atividade = 'Informe a descrição.'
    if (!nova && !form.ativ_cod_atividade.trim()) local.ativ_cod_atividade = 'Informe o código.'
    if (Object.keys(local).length) { setErros(local); focarPrimeiroErro(); return }

    setSalvando(true)
    setErroGeral(null)
    try {
      const dados = paraApi(form)
      const salva = nova ? await api.criarAtividade(dados) : await api.alterarAtividade(id, dados)
      if (nova) {
        avisar(`Atividade ${salva.ativ_cod_atividade} cadastrada.`)
        navegar(`/atividades/${salva.id}`)
        return
      }
      setAtividade(salva)
      const f = paraFormulario(salva)
      setForm(f)
      setOriginal(f)
      setErros({})
      setVersao((v) => v + 1)
      api.apoioAtividades().then(setApoio).catch(() => {})   // um serviço novo pode ter entrado na lista
      avisar('Alterações salvas.')
    } catch (falha) {
      setErros(falha.erros || {})
      setErroGeral(falha.message)
      focarPrimeiroErro()
    } finally {
      setSalvando(false)
    }
  }

  async function excluir() {
    setSalvando(true)
    try {
      await api.excluirAtividade(id)
      avisar('Atividade excluída.')
      setOriginal(form)
      voltarParaPesquisa('/atividades')
    } catch (falha) {
      setErroGeral(falha.message)
    } finally {
      setSalvando(false)
      setDialogo(null)
    }
  }

  function voltar() {
    if (alterado) setDialogo('descartar')
    else voltarParaPesquisa('/atividades')
  }

  // Valores legíveis no histórico (ids viram nomes)
  function formatar(campo, valor) {
    if (valor === null || valor === undefined || valor === '') return 'vazio'
    if (campo === 'grat_id') return apoio.grupos.find((g) => g.id === valor)?.descricao || `grupo ${valor}`
    if (campo === 'svtb_id') return apoio.servicos.find((s) => s.id === valor)?.codigo || `serviço ${valor}`
    if (campo === 'ativ_perm_fora_munic') return valor === 'S' ? 'Sim' : 'Não'
    if (campo === 'cara_sta_classificacao') return apoio.classificacoes.find((o) => o.valor === valor)?.descricao || valor
    if (campo === 'cara_sta_incidencia') return apoio.incidencias.find((o) => o.valor === valor)?.descricao || valor
    if (campo === 'cara_aliquota') return `${String(Number(valor)).replace('.', ',')}%`
    if (DECIMAIS.includes(campo)) return paraTela(valor, 2)
    return String(valor)
  }

  if (carregando) return <div className="pagina"><p className="carregando">Carregando…</p></div>

  if (!nova && !atividade) {
    return (
      <div className="pagina">
        <div className="faixa-erro" role="alert"><IconeAlerta /> {erroGeral}</div>
        <button type="button" className="botao botao--secundario" onClick={() => voltarParaPesquisa('/atividades')}>
          <IconeVoltar /> Voltar para a pesquisa
        </button>
      </div>
    )
  }

  return (
    <div className="pagina">
      <button type="button" className="voltar" onClick={voltar}>
        <IconeVoltar width={16} height={16} /> Voltar para a pesquisa
      </button>

      <header className="ficha__cabecalho">
        <div className="ficha__identidade">
          <p className="ficha__sobre">
            <IconeLoja width={16} height={16} /> {atividade?.ativ_num_cnae ? 'Atividade CNAE' : 'Atividade'}
            {!nova && <span className="ficha__codigo">Código {atividade.ativ_cod_atividade}</span>}
            <span className="codigo-pagina">RF00161</span>
          </p>
          <h1 className="ficha__nome">{nova ? 'Nova atividade' : atividade.ativ_des_atividade}</h1>
        </div>
        {!nova && (
          <div className="ficha__situacao">
            <button type="button" className="botao botao--perigo-suave" onClick={() => setDialogo('excluir')}>
              Excluir atividade
            </button>
          </div>
        )}
      </header>

      {erroGeral && <div className="faixa-erro" role="alert"><IconeAlerta /> {erroGeral}</div>}

      <form ref={formRef} onSubmit={salvar} noValidate className="ficha">
        <section className="secao" aria-labelledby="s-atividade">
          <h2 id="s-atividade" className="secao__titulo">Atividade</h2>
          <div className="grade">
            <Campo rotulo="Código" largura={3} obrigatorio={!nova} erro={erros.ativ_cod_atividade}
                   dica={nova ? 'Deixe em branco para o sistema gerar.' : undefined}>
              {(a) => <input {...a} className="entrada entrada--numero" inputMode="numeric"
                             placeholder={nova ? 'Automático' : undefined} value={form.ativ_cod_atividade}
                             onChange={mudar('ativ_cod_atividade', (v) => v.replace(/[^\d.\-/]/g, '').slice(0, 12))} />}
            </Campo>
            <Campo rotulo="Descrição" obrigatorio largura={9} erro={erros.ativ_des_atividade}>
              {(a) => <input {...a} className="entrada" maxLength={500} value={form.ativ_des_atividade}
                             onChange={mudar('ativ_des_atividade')} />}
            </Campo>
            <Campo rotulo="Grupo de atividade" largura={6} erro={erros.grat_id}>
              {(a) => (
                <select {...a} className="entrada" value={form.grat_id} onChange={mudar('grat_id')}>
                  <option value="">Sem grupo</option>
                  {apoio.grupos.map((g) => <option key={g.id} value={g.id}>{g.id} - {g.descricao}</option>)}
                </select>
              )}
            </Campo>
            <Campo rotulo="Código do serviço (LC 116)" largura={3} erro={erros.cod_servico}
                   dica={!erros.cod_servico && form.cod_servico.trim()
                     ? (servicoEscolhido ? servicoEscolhido.descricao : 'Novo código: entra na lista de serviços ao salvar.')
                     : undefined}>
              {(a) => (
                <>
                  <input {...a} className="entrada entrada--numero" list="lista-servicos" placeholder="Ex.: 7.02"
                         value={form.cod_servico} onChange={mudar('cod_servico', (v) => v.replace(/[^\d.]/g, '').slice(0, 20))} />
                  <datalist id="lista-servicos">
                    {apoio.servicos.map((s) => <option key={s.id} value={s.codigo}>{s.descricao}</option>)}
                  </datalist>
                </>
              )}
            </Campo>
            <Campo rotulo="Permite tributação fora?" obrigatorio largura={3} erro={erros.ativ_perm_fora_munic}>
              {(a) => (
                <select {...a} className="entrada" value={form.ativ_perm_fora_munic} onChange={mudar('ativ_perm_fora_munic')}>
                  <option value="N">Não</option>
                  <option value="S">Sim</option>
                </select>
              )}
            </Campo>
          </div>
        </section>

        <section className="secao" aria-labelledby="s-iss">
          <h2 id="s-iss" className="secao__titulo">ISS</h2>
          <div className="grade">
            <Campo rotulo="Alíquota ISS (%)" largura={3} erro={erros.cara_aliquota}>
              {(a) => <input {...a} className="entrada entrada--numero" inputMode="decimal" placeholder="0,00"
                             value={form.cara_aliquota} onChange={mudar('cara_aliquota', mascaraDecimal)} />}
            </Campo>
            <Campo rotulo="Valor ISS (R$)" largura={3} erro={erros.cara_valor} dica="ISS fixo, quando houver.">
              {(a) => <input {...a} className="entrada entrada--numero" inputMode="decimal" placeholder="0,00"
                             value={form.cara_valor} onChange={mudar('cara_valor', mascaraDecimal)} />}
            </Campo>
            <Campo rotulo="Classificação" largura={3} erro={erros.cara_sta_classificacao}>
              {(a) => (
                <select {...a} className="entrada" value={form.cara_sta_classificacao} onChange={mudar('cara_sta_classificacao')}>
                  <option value="" />
                  {apoio.classificacoes.map((o) => <option key={o.valor} value={o.valor}>{o.descricao}</option>)}
                </select>
              )}
            </Campo>
            <Campo rotulo="Incidência" largura={3} erro={erros.cara_sta_incidencia}>
              {(a) => (
                <select {...a} className="entrada" value={form.cara_sta_incidencia} onChange={mudar('cara_sta_incidencia')}>
                  <option value="" />
                  {apoio.incidencias.map((o) => <option key={o.valor} value={o.valor}>{o.descricao}</option>)}
                </select>
              )}
            </Campo>
            {transporte && (
              <Campo rotulo="Valor transporte (R$)" largura={3} erro={erros.taxa_transporte}
                     dica="Só para a atividade 4923001.">
                {(a) => <input {...a} className="entrada entrada--numero" inputMode="decimal" placeholder="0,00"
                               value={form.taxa_transporte} onChange={mudar('taxa_transporte', mascaraDecimal)} />}
              </Campo>
            )}
          </div>
        </section>

        {!nova && (
          <section className="secao" aria-labelledby="s-historico">
            <h2 id="s-historico" className="secao__titulo">Histórico de alterações</h2>
            <p className="secao__meta">
              Cadastrada em {dataHora(atividade.incluido_em)} por {atividade.incluido_por}.
              {atividade.alterado_em && <> Última alteração em {dataHora(atividade.alterado_em)} por {atividade.alterado_por}.</>}
            </p>
            <Historico carregar={() => api.historicoAtividade(id)} rotulos={ROTULOS} formatar={formatar} versao={versao} />
          </section>
        )}

        <div className={`barra-acoes${alterado || nova ? ' barra-acoes--pendente' : ''}`}>
          <span className="barra-acoes__estado">
            {nova ? 'Preencha os dados e cadastre.' : alterado ? 'Há alterações não salvas.' : 'Tudo salvo.'}
          </span>
          <button type="button" className="botao botao--secundario" onClick={voltar} disabled={salvando}>
            {alterado ? 'Cancelar' : 'Voltar'}
          </button>
          <button type="submit" className="botao botao--primario" disabled={salvando || (!nova && !alterado)}>
            {salvando ? 'Salvando…' : nova ? 'Cadastrar atividade' : 'Salvar alterações'}
          </button>
        </div>
      </form>

      <Confirmacao
        aberta={dialogo === 'excluir'}
        titulo="Excluir esta atividade?"
        rotuloConfirmar="Excluir"
        perigo
        ocupado={salvando}
        onConfirmar={excluir}
        onCancelar={() => setDialogo(null)}
      >
        <p>
          <strong>{atividade?.ativ_cod_atividade} - {atividade?.ativ_des_atividade}</strong> sai do cadastro.
          Se algum contribuinte usar esta atividade, a exclusão é recusada. O histórico continua guardado.
        </p>
      </Confirmacao>

      <Confirmacao
        aberta={dialogo === 'descartar'}
        titulo="Descartar as alterações?"
        rotuloConfirmar="Descartar"
        perigo
        onConfirmar={() => { setDialogo(null); voltarParaPesquisa('/atividades') }}
        onCancelar={() => setDialogo(null)}
      >
        <p>O que você mudou nesta ficha ainda não foi salvo.</p>
      </Confirmacao>
    </div>
  )
}
