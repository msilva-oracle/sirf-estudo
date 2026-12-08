import { useEffect, useState } from 'react'
import { IconeRelogio } from './Icones'

// Histórico campo a campo (tabela sirf.rf_historico), igual para qualquer cadastro.
// carregar: função que busca os registros; rotulos: {coluna: 'Nome amigável'};
// formatar(coluna, valor): texto para mostrar o valor.
function dataHora(iso) {
  return iso ? new Date(iso).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }) : ''
}

export default function Historico({ carregar, rotulos, formatar, versao }) {
  const [registros, setRegistros] = useState(null)

  useEffect(() => {
    carregar().then(setRegistros).catch(() => setRegistros([]))
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [versao])

  if (!registros) return <p className="historico__vazio">Carregando…</p>
  if (!registros.length) return <p className="historico__vazio">Nenhuma alteração registrada.</p>

  return (
    <ol className="historico">
      {registros.map((r) => {
        const campos = Object.entries(r.alteracoes).filter(([c]) => rotulos[c])
        return (
          <li key={r.id} className="historico__item">
            <p className="historico__quem">
              <IconeRelogio width={16} height={16} />
              <span>
                {r.operacao === 'I' ? 'Cadastrado' : r.operacao === 'E' ? 'Excluído' : 'Alterado'} por <strong>{r.usuario}</strong> em {dataHora(r.data_hora)}
              </span>
            </p>
            {r.operacao === 'A' && campos.length > 0 && (
              <dl className="historico__mudancas">
                {campos.map(([campo, { de, para }]) => (
                  <div key={campo} className="historico__mudanca">
                    <dt>{rotulos[campo]}</dt>
                    <dd>
                      <del>{formatar(campo, de)}</del>
                      <ins>{formatar(campo, para)}</ins>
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
