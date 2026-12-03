import { createContext, useCallback, useContext, useState } from 'react'
import { IconeAlerta, IconeCheck } from './Icones'

const ContextoAvisos = createContext(() => {})

export function useAvisar() {
  return useContext(ContextoAvisos)
}

// Mensagens rápidas no canto da tela ("Alterações salvas.")
export function ProvedorAvisos({ children }) {
  const [avisos, setAvisos] = useState([])

  const avisar = useCallback((texto, tipo = 'sucesso') => {
    const id = Date.now() + Math.random()
    setAvisos((lista) => [...lista, { id, texto, tipo }])
    setTimeout(() => setAvisos((lista) => lista.filter((a) => a.id !== id)), 4000)
  }, [])

  return (
    <ContextoAvisos.Provider value={avisar}>
      {children}
      <div className="avisos" aria-live="polite">
        {avisos.map((a) => (
          <div key={a.id} className={`aviso aviso--${a.tipo}`}>
            {a.tipo === 'erro' ? <IconeAlerta /> : <IconeCheck />}
            <span>{a.texto}</span>
          </div>
        ))}
      </div>
    </ContextoAvisos.Provider>
  )
}
