import { useEffect, useRef } from 'react'

// Janela de confirmação usando o <dialog> nativo (foco e tecla Esc já funcionam)
export default function Confirmacao({ aberta, titulo, children, rotuloConfirmar, perigo, ocupado, onConfirmar, onCancelar }) {
  const ref = useRef(null)

  useEffect(() => {
    const dialogo = ref.current
    if (!dialogo) return
    if (aberta && !dialogo.open) dialogo.showModal()
    if (!aberta && dialogo.open) dialogo.close()
  }, [aberta])

  return (
    <dialog ref={ref} className="confirmacao" onCancel={(e) => { e.preventDefault(); onCancelar() }}>
      <h2 className="confirmacao__titulo">{titulo}</h2>
      <div className="confirmacao__texto">{children}</div>
      <div className="confirmacao__acoes">
        <button type="button" className="botao botao--secundario" onClick={onCancelar} disabled={ocupado}>
          Cancelar
        </button>
        <button type="button" className={`botao ${perigo ? 'botao--perigo' : 'botao--primario'}`}
                onClick={onConfirmar} disabled={ocupado}>
          {ocupado ? 'Aguarde…' : rotuloConfirmar}
        </button>
      </div>
    </dialog>
  )
}
