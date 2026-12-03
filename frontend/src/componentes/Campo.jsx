import { useId } from 'react'

// Rótulo + controle + dica/erro, com ligações de acessibilidade.
// `largura` usa a grade de 12 colunas da ficha (3 = um quarto, 6 = metade...).
export default function Campo({ rotulo, erro, dica, largura = 6, obrigatorio, children, extra }) {
  const id = useId()
  const idAjuda = `${id}-ajuda`
  const temAjuda = Boolean(erro || dica)
  const controle = typeof children === 'function'
    ? children({ id, 'aria-invalid': erro ? true : undefined, 'aria-describedby': temAjuda ? idAjuda : undefined })
    : children

  return (
    <div className={`campo col-${largura}${erro ? ' campo--erro' : ''}`}>
      <label className="campo__rotulo" htmlFor={id}>
        {rotulo}
        {obrigatorio && <span className="campo__obrigatorio" aria-hidden="true"> *</span>}
      </label>
      <div className="campo__controle">
        {controle}
        {extra}
      </div>
      {temAjuda && (
        <p id={idAjuda} className={erro ? 'campo__erro' : 'campo__dica'} role={erro ? 'alert' : undefined}>
          {erro || dica}
        </p>
      )}
    </div>
  )
}
