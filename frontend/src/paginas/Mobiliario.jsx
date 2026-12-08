import { IconeEmpresa, IconeLoja, IconePessoa } from '../componentes/Icones'

// Telas do módulo Mobiliário. Atividades já está na nova versão; as outras vêm em seguida.
const TELAS = [
  { nome: 'Atividades', descricao: 'CNAE e atividades municipais, com alíquota e valor de ISS',
    icone: IconeLoja, link: '#/atividades', pagina: 'RF00160' },
  { nome: 'Contribuintes', descricao: 'Inscrição mobiliária, atividades, locais e responsáveis',
    icone: IconeEmpresa, pagina: 'RF00155' },
  { nome: 'Não estabelecidos', descricao: 'Prestadores de fora do município',
    icone: IconePessoa, pagina: 'RF00212' },
]

export default function Mobiliario() {
  return (
    <div className="pagina pagina--media">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">Mobiliário</h1>
          <p className="pagina__subtitulo">Cadastro das empresas e atividades econômicas do município</p>
        </div>
      </header>

      <ul className="modulos">
        {TELAS.map(({ nome, descricao, icone: Icone, link, pagina }) => (
          <li key={nome}>
            {link ? (
              <a href={link} className="modulo modulo--turquesa" title={descricao}>
                <span className="modulo__icone"><Icone width={24} height={24} /></span>
                <span className="modulo__nome">{nome}</span>
                <span className="modulo__estado modulo__estado--pronto">Disponível</span>
                <span className="codigo-pagina modulo__codigo">{pagina}</span>
              </a>
            ) : (
              <div className="modulo modulo--turquesa modulo--indisponivel" aria-disabled="true" title={descricao}>
                <span className="modulo__icone"><Icone width={24} height={24} /></span>
                <span className="modulo__nome">{nome}</span>
                <span className="modulo__estado">Em migração</span>
              </div>
            )}
          </li>
        ))}
      </ul>
    </div>
  )
}
