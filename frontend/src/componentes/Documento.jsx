import { formatar } from '../documentos'

// Mostra CPF/CNPJ formatado. No CNPJ alfanumérico, as letras ganham destaque:
// é a informação nova do sistema e ajuda o atendente a conferir com o cartão CNPJ.
export default function Documento({ valor, tamanho = 'normal' }) {
  if (!valor) return <span className="doc doc--vazio">Sem documento</span>
  const texto = formatar(valor)
  const alfa = /[A-Z]/.test(valor)
  // Separa em trechos: letras seguidas viram um destaque só ("ABC"), não três
  const trechos = texto.match(/[A-Z]+|[0-9]+|[./-]/g) || []
  return (
    <span className={`doc doc--${tamanho}`} aria-label={texto}>
      {trechos.map((t, i) => (
        <span key={i} className={/[A-Z]/.test(t) ? 'doc__letra' : /[./-]/.test(t) ? 'doc__sep' : undefined}>{t}</span>
      ))}
      {alfa && tamanho !== 'grande' && <span className="doc__selo" title="CNPJ alfanumérico">alfa</span>}
    </span>
  )
}
