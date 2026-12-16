import {
  IconeAtendimento, IconeCasa, IconeChat, IconeCobranca, IconeEngrenagem, IconeLoja, IconeLupa, IconeMapa,
  IconeMartelo, IconeMoedas, IconePessoas, IconeEmail, IconeCelular,
} from '../componentes/Icones'

// Os módulos do SIRF atual. Cada um tem a sua cor, para ser reconhecido de relance.
// Os que já têm tela nova levam link; os outros aparecem como "Em migração".
const MODULOS = [
  { nome: 'Logradouros e faces de quadra', cor: 'ambar', icone: IconeMapa },
  { nome: 'Imobiliário', cor: 'azul', icone: IconeCasa },
  { nome: 'Mobiliário', cor: 'turquesa', icone: IconeLoja, link: '#/mobiliario', pagina: 'RF00160' },
  { nome: 'Atende Fácil', cor: 'rosa', icone: IconeAtendimento },
  { nome: 'Arrecadação', cor: 'verde', icone: IconeMoedas },
  { nome: 'Cobrança administrativa', cor: 'laranja', icone: IconeCobranca },
  { nome: 'Fiscalização', cor: 'anil', icone: IconeLupa },
  { nome: 'Pessoas', cor: 'petroleo', icone: IconePessoas, link: '#/pessoas', pagina: 'RF00016' },
  { nome: 'Dívida ativa e execução fiscal', cor: 'vermelho', icone: IconeMartelo },
  { nome: 'Assistente IA (Gemini)', cor: 'violeta', icone: IconeChat, link: '#/chat', pagina: 'IA' },
  { nome: 'WhatsApp (central de comunicação)', cor: 'verde', icone: IconeAtendimento, link: '#/whatsapp', pagina: 'COM' },
  { nome: 'E-mail (central de comunicação)', cor: 'azul', icone: IconeEmail, link: '#/email', pagina: 'COM' },
  { nome: 'SMS (central de comunicação)', cor: 'laranja', icone: IconeCelular, link: '#/sms', pagina: 'COM' },
  { nome: 'Configurações', cor: 'ardosia', icone: IconeEngrenagem },
]

function saudacao() {
  const hora = new Date().getHours()
  if (hora < 12) return 'Bom dia'
  if (hora < 18) return 'Boa tarde'
  return 'Boa noite'
}

export default function Menu({ usuario }) {
  const primeiroNome = (usuario.nome || '').split(' ')[0]
  const prontos = MODULOS.filter((m) => m.link)

  return (
    <div className="pagina pagina--media">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">{saudacao()}, {primeiroNome}</h1>
          <p className="pagina__subtitulo">Selecione o módulo em que deseja trabalhar.</p>
        </div>
        <p className="modulos__progresso">
          {prontos.length} de {MODULOS.length} módulos na nova versão
        </p>
      </header>

      <ul className="modulos">
        {MODULOS.map(({ nome, cor, icone: Icone, link, pagina }) => (
          <li key={nome}>
            {link ? (
              <a href={link} className={`modulo modulo--${cor}`}>
                <span className="modulo__icone"><Icone width={24} height={24} /></span>
                <span className="modulo__nome">{nome}</span>
                <span className="modulo__estado modulo__estado--pronto">Disponível</span>
                <span className="codigo-pagina modulo__codigo">{pagina}</span>
              </a>
            ) : (
              <div className={`modulo modulo--${cor} modulo--indisponivel`} aria-disabled="true">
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
