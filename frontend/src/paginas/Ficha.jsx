// Página RF00017 - Ficha da pessoa (inclusão e alteração)
import { useEffect, useMemo, useRef, useState } from 'react'
import { api } from '../api'
import { cnpjAlfanumerico, cnpjValido, cpfValido, formatar, mascaraCnpj, mascaraCpf, mascaraTelefone, normalizar } from '../documentos'
import { navegar, voltarParaPesquisa } from '../rotas'
import Campo from '../componentes/Campo'
import Confirmacao from '../componentes/Confirmacao'
import Documento from '../componentes/Documento'
import { useAvisar } from '../componentes/Avisos'
import { IconeAlerta, IconeCheck, IconeEmpresa, IconePessoa, IconeRelogio, IconeVoltar } from '../componentes/Icones'

const UFS = ['AC', 'AL', 'AM', 'AP', 'BA', 'CE', 'DF', 'ES', 'GO', 'MA', 'MG', 'MS', 'MT', 'PA',
  'PB', 'PE', 'PI', 'PR', 'RJ', 'RN', 'RO', 'RR', 'RS', 'SC', 'SE', 'SP', 'TO']

const TELEFONES = ['cara_tel_celular', 'cara_tel_residencial', 'cara_tel_comercial', 'cara_tel_contato']
const INTEIROS = ['cara_cod_anterior', 'cara_qtd_imoveis', 'cara_qtd_empresas', 'cara_nu_ord_classe']

const VAZIO = {
  pess_tip_pessoa: 'F', pess_nom_pessoa: '', pess_nom_fantasia: '',
  pess_num_cpf: '', pess_num_cgc: '', pess_num_rg: '', pess_nom_orgao: '', pess_nom_uf: '',
  sta_servidor: '',
  cara_cod_anterior: '', cara_qtd_imoveis: '', cara_qtd_empresas: '', cara_nu_ord_classe: '',
  cara_tel_celular: '', cara_tel_residencial: '', cara_tel_comercial: '', cara_tel_contato: '',
  cara_email: '', cara_orgao_competente: '', cara_nr_orgao: '', cara_dat_orgao: '',
}

// Nomes amigáveis das colunas, usados no histórico
const ROTULOS = {
  pess_tip_pessoa: 'Tipo de pessoa', pess_nom_pessoa: 'Nome', pess_nom_fantasia: 'Nome fantasia',
  pess_num_cpf: 'CPF', pess_num_cgc: 'CNPJ', pess_num_rg: 'RG', pess_nom_orgao: 'Órgão expedidor',
  pess_nom_uf: 'UF', sta_servidor: 'Servidor público', sta_ativo: 'Situação',
  cara_cod_anterior: 'Código anterior', cara_qtd_imoveis: 'Quantidade de imóveis',
  cara_qtd_empresas: 'Quantidade de empresas', cara_nu_ord_classe: 'Nº ord. classe',
  cara_tel_celular: 'Celular', cara_tel_residencial: 'Telefone residencial',
  cara_tel_comercial: 'Telefone comercial', cara_tel_contato: 'Telefone de contato', cara_email: 'E-mail',
  cara_orgao_competente: 'Órgão competente', cara_nr_orgao: 'Nº no órgão competente', cara_dat_orgao: 'Data no órgão',
}

function paraFormulario(p) {
  const f = { ...VAZIO }
  for (const campo of Object.keys(VAZIO)) {
    const valor = p[campo]
    f[campo] = valor === null || valor === undefined ? '' : String(valor)
  }
  f.pess_num_cpf = mascaraCpf(f.pess_num_cpf)
  f.pess_num_cgc = mascaraCnpj(f.pess_num_cgc)
  for (const t of TELEFONES) f[t] = mascaraTelefone(f[t])
  return f
}

function paraApi(f) {
  const d = {}
  for (const [campo, valor] of Object.entries(f)) {
    const v = typeof valor === 'string' ? valor.trim() : valor
    d[campo] = v === '' ? null : v
  }
  for (const campo of INTEIROS) d[campo] = d[campo] === null ? null : Number(d[campo])
  return d
}

function dataHora(iso) {
  if (!iso) return ''
  return new Date(iso).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' })
}

function valorLegivel(campo, valor) {
  if (valor === null || valor === undefined || valor === '') return 'vazio'
  if (campo === 'pess_num_cpf' || campo === 'pess_num_cgc') return formatar(valor)
  if (campo === 'pess_tip_pessoa') return valor === 'F' ? 'Física' : 'Jurídica'
  if (campo === 'sta_ativo') return valor === 'S' ? 'Ativa' : 'Inativa'
  if (campo === 'sta_servidor') return valor === 'S' ? 'Sim' : 'Não'
  if (TELEFONES.includes(campo)) return mascaraTelefone(String(valor))
  if (/^\d{4}-\d{2}-\d{2}$/.test(String(valor))) return String(valor).split('-').reverse().join('/')
  return String(valor)
}

// Mostra, enquanto o usuário digita, se o CPF/CNPJ está completo e válido
function situacaoDocumento(tipo, valor) {
  const doc = normalizar(valor)
  const tamanho = tipo === 'F' ? 11 : 14
  if (!doc) return null
  if (doc.length < tamanho) return { ok: false, texto: `Faltam ${tamanho - doc.length} caracteres.` }
  const valido = tipo === 'F' ? cpfValido(doc) : cnpjValido(doc)
  if (!valido) return { ok: false, texto: tipo === 'F' ? 'CPF inválido. Confira os números.' : 'CNPJ inválido. Confira as letras e os números.' }
  return { ok: true, texto: tipo === 'J' && cnpjAlfanumerico(doc) ? 'CNPJ alfanumérico válido.' : 'Documento válido.' }
}

function Historico({ id, versao }) {
  const [registros, setRegistros] = useState(null)
  useEffect(() => {
    api.historicoPessoa(id).then(setRegistros).catch(() => setRegistros([]))
  }, [id, versao])

  if (!registros) return <p className="historico__vazio">Carregando…</p>
  if (!registros.length) return <p className="historico__vazio">Nenhuma alteração registrada.</p>

  return (
    <ol className="historico">
      {registros.map((r) => {
        const campos = Object.entries(r.alteracoes).filter(([c]) => ROTULOS[c])
        return (
          <li key={r.id} className="historico__item">
            <p className="historico__quem">
              <IconeRelogio width={16} height={16} />
              <span>
                {r.operacao === 'I' ? 'Cadastrado' : r.operacao === 'E' ? 'Excluído' : 'Alterado'} por <strong>{r.usuario}</strong> em {dataHora(r.data_hora)}
              </span>
            </p>
            {r.operacao === 'A' && (
              <dl className="historico__mudancas">
                {campos.map(([campo, { de, para }]) => (
                  <div key={campo} className="historico__mudanca">
                    <dt>{ROTULOS[campo]}</dt>
                    <dd>
                      <del>{valorLegivel(campo, de)}</del>
                      <ins>{valorLegivel(campo, para)}</ins>
                    </dd>
                  </div>
                ))}
              </dl>
            )}
          </li>
        )
      })}
    </ol>
  )
}

export default function Ficha({ id }) {
  const nova = !id
  const avisar = useAvisar()
  const [pessoa, setPessoa] = useState(null)
  const [form, setForm] = useState(VAZIO)
  const [original, setOriginal] = useState(VAZIO)
  const [erros, setErros] = useState({})
  const [erroGeral, setErroGeral] = useState(null)
  const [carregando, setCarregando] = useState(!nova)
  const [salvando, setSalvando] = useState(false)
  const [dialogo, setDialogo] = useState(null)        // 'inativar' | 'ativar' | 'descartar'
  const [versao, setVersao] = useState(0)              // recarrega o histórico após salvar
  const formRef = useRef(null)

  useEffect(() => {
    if (nova) return
    api.obterPessoa(id)
      .then((p) => { setPessoa(p); const f = paraFormulario(p); setForm(f); setOriginal(f) })
      .catch((e) => setErroGeral(e.message))
      .finally(() => setCarregando(false))
  }, [id, nova])

  const alterado = useMemo(() => JSON.stringify(form) !== JSON.stringify(original), [form, original])

  // Avisa antes de fechar a aba com alterações não salvas
  useEffect(() => {
    if (!alterado) return
    const aoSair = (e) => { e.preventDefault(); e.returnValue = '' }
    window.addEventListener('beforeunload', aoSair)
    return () => window.removeEventListener('beforeunload', aoSair)
  }, [alterado])

  const fisica = form.pess_tip_pessoa === 'F'
  const docSituacao = situacaoDocumento(form.pess_tip_pessoa, fisica ? form.pess_num_cpf : form.pess_num_cgc)

  function mudar(campo, transformar) {
    return (e) => {
      const valor = transformar ? transformar(e.target.value) : e.target.value
      setForm((f) => ({ ...f, [campo]: valor }))
      if (erros[campo]) setErros((er) => { const { [campo]: _, ...resto } = er; return resto })
    }
  }

  function mudarTipo(tipo) {
    // Como a ação dinâmica TIPO_PESSOA: troca o documento usado e limpa o outro
    setForm((f) => ({ ...f, pess_tip_pessoa: tipo, pess_num_cpf: tipo === 'J' ? '' : f.pess_num_cpf,
                      pess_num_cgc: tipo === 'F' ? '' : f.pess_num_cgc }))
    setErros({})
  }

  function focarPrimeiroErro() {
    requestAnimationFrame(() => formRef.current?.querySelector('[aria-invalid="true"]')?.focus())
  }

  async function salvar(e) {
    e.preventDefault()
    // Conferência rápida na tela; a API confere tudo de novo
    const local = {}
    if (!form.pess_nom_pessoa.trim()) local.pess_nom_pessoa = fisica ? 'Informe o nome.' : 'Informe a razão social.'
    if (docSituacao && !docSituacao.ok) local[fisica ? 'pess_num_cpf' : 'pess_num_cgc'] = docSituacao.texto
    if (Object.keys(local).length) { setErros(local); focarPrimeiroErro(); return }

    setSalvando(true)
    setErroGeral(null)
    try {
      const dados = paraApi(form)
      const salva = nova ? await api.criarPessoa(dados) : await api.alterarPessoa(id, dados)
      if (nova) {
        avisar('Pessoa cadastrada.')
        navegar(`/pessoas/${salva.id}`)
        return
      }
      setPessoa(salva)
      const f = paraFormulario(salva)
      setForm(f)
      setOriginal(f)
      setErros({})
      setVersao((v) => v + 1)
      avisar('Alterações salvas.')
    } catch (falha) {
      setErros(falha.erros || {})
      setErroGeral(falha.message)
      focarPrimeiroErro()
    } finally {
      setSalvando(false)
    }
  }

  async function confirmarSituacao() {
    setSalvando(true)
    try {
      const ativar = dialogo === 'ativar'
      const salva = ativar ? await api.ativarPessoa(id) : await api.inativarPessoa(id)
      setPessoa(salva)
      setVersao((v) => v + 1)
      avisar(ativar ? 'Pessoa ativada.' : 'Pessoa inativada.')
    } catch (falha) {
      avisar(falha.message, 'erro')
    } finally {
      setSalvando(false)
      setDialogo(null)
    }
  }

  function voltar() {
    if (alterado) setDialogo('descartar')
    else voltarParaPesquisa()
  }

  if (carregando) return <div className="pagina"><p className="carregando">Carregando…</p></div>

  if (!nova && !pessoa) {
    return (
      <div className="pagina">
        <div className="faixa-erro" role="alert"><IconeAlerta /> {erroGeral}</div>
        <button type="button" className="botao botao--secundario" onClick={voltarParaPesquisa}>
          <IconeVoltar /> Voltar para a pesquisa
        </button>
      </div>
    )
  }

  const ativa = pessoa?.sta_ativo === 'S'
  const docAtual = pessoa?.pess_num_cpf || pessoa?.pess_num_cgc

  return (
    <div className="pagina">
      <button type="button" className="voltar" onClick={voltar}>
        <IconeVoltar width={16} height={16} /> Voltar para a pesquisa
      </button>

      <header className="ficha__cabecalho">
        <div className="ficha__identidade">
          <p className="ficha__sobre">
            {form.pess_tip_pessoa === 'F'
              ? <><IconePessoa width={16} height={16} /> Pessoa física</>
              : <><IconeEmpresa width={16} height={16} /> Pessoa jurídica</>}
            {!nova && <span className="ficha__codigo">Código {pessoa.id}</span>}
            <span className="codigo-pagina">RF00017</span>
          </p>
          <h1 className="ficha__nome">{nova ? 'Nova pessoa' : pessoa.pess_nom_pessoa}</h1>
          {!nova && docAtual && <Documento valor={docAtual} tamanho="grande" />}
          {!nova && pessoa.pess_num_cgc && cnpjAlfanumerico(pessoa.pess_num_cgc) && (
            <p className="ficha__nota">CNPJ alfanumérico: as letras destacadas fazem parte do número.</p>
          )}
        </div>
        {!nova && (
          <div className="ficha__situacao">
            <span className={`situacao situacao--grande situacao--${ativa ? 'ativa' : 'inativa'}`}>
              {ativa ? 'Ativa' : 'Inativa'}
            </span>
            {ativa ? (
              <button type="button" className="botao botao--perigo-suave" onClick={() => setDialogo('inativar')}>
                Suspender / inativar
              </button>
            ) : (
              <button type="button" className="botao botao--secundario" onClick={() => setDialogo('ativar')}>
                Ativar
              </button>
            )}
          </div>
        )}
      </header>

      {erroGeral && <div className="faixa-erro" role="alert"><IconeAlerta /> {erroGeral}</div>}

      <form ref={formRef} onSubmit={salvar} noValidate className="ficha">
        {/* Região "Pessoas" da página 17 */}
        <section className="secao" aria-labelledby="s-identificacao">
          <h2 id="s-identificacao" className="secao__titulo">Identificação</h2>
          <div className="grade">
            <div className="col-12">
              <div className="segmentos segmentos--grande" role="radiogroup" aria-label="Tipo de pessoa">
                {[['F', 'Pessoa física', IconePessoa], ['J', 'Pessoa jurídica', IconeEmpresa]].map(([v, texto, Icone]) => (
                  <button key={v} type="button" role="radio" aria-checked={form.pess_tip_pessoa === v}
                          className={`segmentos__opcao${form.pess_tip_pessoa === v ? ' segmentos__opcao--ativa' : ''}`}
                          onClick={() => mudarTipo(v)}>
                    <Icone width={16} height={16} /> {texto}
                  </button>
                ))}
              </div>
            </div>

            <Campo rotulo={fisica ? 'Nome' : 'Razão social'} obrigatorio largura={fisica ? 12 : 7} erro={erros.pess_nom_pessoa}>
              {(a) => <input {...a} className="entrada" maxLength={250} value={form.pess_nom_pessoa}
                             onChange={mudar('pess_nom_pessoa')} />}
            </Campo>
            {!fisica && (
              <Campo rotulo="Nome fantasia" largura={5} erro={erros.pess_nom_fantasia}>
                {(a) => <input {...a} className="entrada" maxLength={100} value={form.pess_nom_fantasia}
                               onChange={mudar('pess_nom_fantasia')} />}
              </Campo>
            )}

            {fisica ? (
              <Campo rotulo="CPF" obrigatorio largura={4} erro={erros.pess_num_cpf}
                     dica={!erros.pess_num_cpf && docSituacao?.texto}
                     extra={docSituacao?.ok && <IconeCheck className="campo__ok" />}>
                {(a) => <input {...a} className="entrada entrada--doc" inputMode="numeric" placeholder="000.000.000-00"
                               value={form.pess_num_cpf} onChange={mudar('pess_num_cpf', mascaraCpf)} />}
              </Campo>
            ) : (
              <Campo rotulo="CNPJ" obrigatorio largura={4} erro={erros.pess_num_cgc}
                     dica={!erros.pess_num_cgc && (docSituacao?.texto || 'Aceita o novo formato com letras, como 12.ABC.345/01DE-35.')}
                     extra={docSituacao?.ok && <IconeCheck className="campo__ok" />}>
                {(a) => <input {...a} className="entrada entrada--doc" autoCapitalize="characters" placeholder="00.000.000/0000-00"
                               value={form.pess_num_cgc} onChange={mudar('pess_num_cgc', mascaraCnpj)} />}
              </Campo>
            )}

            {fisica && (
              <>
                <Campo rotulo="RG" largura={3} erro={erros.pess_num_rg}>
                  {(a) => <input {...a} className="entrada" maxLength={20} value={form.pess_num_rg} onChange={mudar('pess_num_rg')} />}
                </Campo>
                <Campo rotulo="Órgão expedidor" largura={3} erro={erros.pess_nom_orgao}>
                  {(a) => <input {...a} className="entrada" maxLength={30} value={form.pess_nom_orgao} onChange={mudar('pess_nom_orgao')} />}
                </Campo>
                <Campo rotulo="UF" largura={2} erro={erros.pess_nom_uf}>
                  {(a) => (
                    <select {...a} className="entrada" value={form.pess_nom_uf} onChange={mudar('pess_nom_uf')}>
                      <option value="" />
                      {UFS.map((uf) => <option key={uf}>{uf}</option>)}
                    </select>
                  )}
                </Campo>
                <Campo rotulo="Servidor público" largura={4} erro={erros.sta_servidor}>
                  {(a) => (
                    <select {...a} className="entrada" value={form.sta_servidor} onChange={mudar('sta_servidor')}>
                      <option value="">Não informado</option>
                      <option value="S">Sim</option>
                      <option value="N">Não</option>
                    </select>
                  )}
                </Campo>
              </>
            )}
          </div>
        </section>

        {/* Região "Características" da página 17 */}
        <section className="secao" aria-labelledby="s-contatos">
          <h2 id="s-contatos" className="secao__titulo">Contatos</h2>
          <div className="grade">
            <Campo rotulo="E-mail" largura={6} erro={erros.cara_email}>
              {(a) => <input {...a} type="email" className="entrada" maxLength={254} value={form.cara_email}
                             onChange={mudar('cara_email')} />}
            </Campo>
            <Campo rotulo="Celular" largura={3} erro={erros.cara_tel_celular}>
              {(a) => <input {...a} type="tel" className="entrada" value={form.cara_tel_celular}
                             onChange={mudar('cara_tel_celular', mascaraTelefone)} placeholder="(16) 99999-9999" />}
            </Campo>
            <Campo rotulo="Telefone de contato" largura={3} erro={erros.cara_tel_contato}>
              {(a) => <input {...a} type="tel" className="entrada" value={form.cara_tel_contato}
                             onChange={mudar('cara_tel_contato', mascaraTelefone)} />}
            </Campo>
            <Campo rotulo="Telefone residencial" largura={3} erro={erros.cara_tel_residencial}>
              {(a) => <input {...a} type="tel" className="entrada" value={form.cara_tel_residencial}
                             onChange={mudar('cara_tel_residencial', mascaraTelefone)} />}
            </Campo>
            <Campo rotulo="Telefone comercial" largura={3} erro={erros.cara_tel_comercial}>
              {(a) => <input {...a} type="tel" className="entrada" value={form.cara_tel_comercial}
                             onChange={mudar('cara_tel_comercial', mascaraTelefone)} />}
            </Campo>
          </div>
        </section>

        <section className="secao" aria-labelledby="s-caracteristicas">
          <h2 id="s-caracteristicas" className="secao__titulo">Características</h2>
          <div className="grade">
            <Campo rotulo="Órgão competente" largura={4} erro={erros.cara_orgao_competente} dica="Conselho profissional, como CRC ou OAB.">
              {(a) => <input {...a} className="entrada" maxLength={100} value={form.cara_orgao_competente}
                             onChange={mudar('cara_orgao_competente')} />}
            </Campo>
            <Campo rotulo="Nº no órgão competente" largura={4} erro={erros.cara_nr_orgao}>
              {(a) => <input {...a} className="entrada" maxLength={100} value={form.cara_nr_orgao}
                             onChange={mudar('cara_nr_orgao')} />}
            </Campo>
            <Campo rotulo="Data no órgão" largura={4} erro={erros.cara_dat_orgao}>
              {(a) => <input {...a} type="date" className="entrada" value={form.cara_dat_orgao}
                             onChange={mudar('cara_dat_orgao')} />}
            </Campo>
            {[
              ['cara_cod_anterior', 'Código anterior'],
              ['cara_qtd_imoveis', 'Quantidade de imóveis'],
              ['cara_qtd_empresas', 'Quantidade de empresas'],
              ['cara_nu_ord_classe', 'Nº ord. classe'],
            ].map(([campo, rotulo]) => (
              <Campo key={campo} rotulo={rotulo} largura={3} erro={erros[campo]}>
                {(a) => <input {...a} className="entrada entrada--numero" inputMode="numeric" value={form[campo]}
                               onChange={mudar(campo, (v) => v.replace(/\D/g, '').slice(0, 12))} />}
              </Campo>
            ))}
          </div>
        </section>

        {!nova && (
          <>
            {/* Região "Responsável(is)" da página 17 */}
            <section className="secao" aria-labelledby="s-responsaveis">
              <h2 id="s-responsaveis" className="secao__titulo">Responsabilidades</h2>
              <p className="secao__vazio">
                Os imóveis e empresas ligados a esta pessoa vão aparecer aqui quando o módulo Imobiliário for migrado.
              </p>
            </section>

            <section className="secao" aria-labelledby="s-historico">
              <h2 id="s-historico" className="secao__titulo">Histórico de alterações</h2>
              <p className="secao__meta">
                Cadastrada em {dataHora(pessoa.cara_dat_inclusao)} por {pessoa.cara_nom_usuario_inclusao}.
                {pessoa.cara_dat_alteracao && <> Última alteração em {dataHora(pessoa.cara_dat_alteracao)} por {pessoa.cara_nom_usuario_alteracao}.</>}
              </p>
              <Historico id={id} versao={versao} />
            </section>
          </>
        )}

        <div className={`barra-acoes${alterado || nova ? ' barra-acoes--pendente' : ''}`}>
          <span className="barra-acoes__estado">
            {nova ? 'Preencha os dados e cadastre.' : alterado ? 'Há alterações não salvas.' : 'Tudo salvo.'}
          </span>
          <button type="button" className="botao botao--secundario" onClick={voltar} disabled={salvando}>
            {alterado ? 'Cancelar' : 'Voltar'}
          </button>
          <button type="submit" className="botao botao--primario" disabled={salvando || (!nova && !alterado)}>
            {salvando ? 'Salvando…' : nova ? 'Cadastrar pessoa' : 'Salvar alterações'}
          </button>
        </div>
      </form>

      <Confirmacao
        aberta={dialogo === 'inativar' || dialogo === 'ativar'}
        titulo={dialogo === 'ativar' ? 'Ativar esta pessoa?' : 'Inativar esta pessoa?'}
        rotuloConfirmar={dialogo === 'ativar' ? 'Ativar' : 'Inativar'}
        perigo={dialogo === 'inativar'}
        ocupado={salvando}
        onConfirmar={confirmarSituacao}
        onCancelar={() => setDialogo(null)}
      >
        {dialogo === 'inativar'
          ? <p><strong>{pessoa?.pess_nom_pessoa}</strong> deixa de aparecer como ativa. O cadastro e o histórico continuam guardados e ela pode ser ativada de novo.</p>
          : <p><strong>{pessoa?.pess_nom_pessoa}</strong> volta a ficar ativa.</p>}
      </Confirmacao>

      <Confirmacao
        aberta={dialogo === 'descartar'}
        titulo="Descartar as alterações?"
        rotuloConfirmar="Descartar"
        perigo
        onConfirmar={() => { setDialogo(null); voltarParaPesquisa() }}
        onCancelar={() => setDialogo(null)}
      >
        <p>O que você mudou nesta ficha ainda não foi salvo.</p>
      </Confirmacao>
    </div>
  )
}
