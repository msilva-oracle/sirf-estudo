import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import App from './App'
import { ProvedorAvisos } from './componentes/Avisos'
import './estilos.css'

createRoot(document.getElementById('root')).render(
  <StrictMode>
    <ProvedorAvisos>
      <App />
    </ProvedorAvisos>
  </StrictMode>,
)
