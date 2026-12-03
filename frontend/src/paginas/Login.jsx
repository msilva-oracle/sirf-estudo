import { useState } from 'react'
import { api } from '../api'
import { IconeAlerta } from '../componentes/Icones'

export default function Login({ aviso, onEntrar }) {
  const [login, setLogin] = useState('')
  const [senha, setSenha] = useState('')
  const [erro, setErro] = useState(null)
  const [entrando, setEntrando] = useState(false)

  async function entrar(e) {
    e.preventDefault()
    if (!login.trim() || !senha) {
      setErro('Informe o usuário e a senha.')
      return
    }
    setEntrando(true)
    setErro(null)
    try {
      onEntrar(await api.entrar(login.trim(), senha))
    } catch (falha) {
      setErro(falha.message)
      setSenha('')
    } finally {
      setEntrando(false)
    }
  }

  return (
    <div className="login">
      <section className="login__marca" aria-hidden="true">
        <span className="login__sigla">SIRF</span>
        <p className="login__frase">Cadastro tributário da Prefeitura Modelo</p>
        <div className="login__documento">
          <span>12.</span><span className="doc__letra">ABC</span><span>.345/01</span>
          <span className="doc__letra">DE</span><span>-35</span>
        </div>
        <p className="login__legenda">Pronto para o CNPJ alfanumérico</p>
      </section>

      <section className="login__painel">
        <form className="login__form" onSubmit={entrar} noValidate>
          <h1 className="login__titulo">Entrar</h1>
          <p className="login__subtitulo">Use seu usuário e senha do SIRF.</p>

          {(erro || aviso) && (
            <div className="faixa-erro" role="alert">
              <IconeAlerta /> {erro || aviso}
            </div>
          )}

          <label className="campo__rotulo" htmlFor="login-usuario">Usuário</label>
          <input id="login-usuario" className="entrada" autoComplete="username" autoFocus
                 value={login} onChange={(e) => setLogin(e.target.value.toUpperCase())} />

          <label className="campo__rotulo" htmlFor="login-senha">Senha</label>
          <input id="login-senha" className="entrada" type="password" autoComplete="current-password"
                 value={senha} onChange={(e) => setSenha(e.target.value)} />

          <button type="submit" className="botao botao--primario botao--largo" disabled={entrando}>
            {entrando ? 'Entrando…' : 'Entrar'}
          </button>
        </form>
      </section>
    </div>
  )
}
