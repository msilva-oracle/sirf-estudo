import { IconeAtendimento, IconeCelular, IconeChat, IconeEmail } from '../componentes/Icones'

// Central de comunicação: os canais de contato com o contribuinte num lugar só.
// Usa os mesmos cartões do menu principal (classes .modulos / .modulo).
const CANAIS = [
  { nome: 'WhatsApp', descricao: 'Conversas com o contribuinte e atendente virtual', cor: 'verde', icone: IconeAtendimento, link: '#/whatsapp', pagina: 'COM' },
  { nome: 'Assistente IA (chatbot)', descricao: 'Perguntas sobre o cadastro, respondidas pela IA', cor: 'violeta', icone: IconeChat, link: '#/chat', pagina: 'IA' },
  { nome: 'E-mail', descricao: 'Envio por modelo ou texto livre (Brevo)', cor: 'azul', icone: IconeEmail, link: '#/email', pagina: 'COM' },
  { nome: 'SMS', descricao: 'Envio por modelo ou texto livre (Vonage)', cor: 'laranja', icone: IconeCelular, link: '#/sms', pagina: 'COM' },
]

export default function Comunicacao() {
  return (
    <div className="pagina pagina--media">
      <header className="pagina__topo">
        <div>
          <h1 className="pagina__titulo">Central de comunicação</h1>
          <p className="pagina__subtitulo">E-mail, SMS, WhatsApp e atendimento por inteligência artificial.</p>
        </div>
      </header>

      <ul className="modulos">
        {CANAIS.map(({ nome, descricao, cor, icone: Icone, link, pagina }) => (
          <li key={nome}>
            <a href={link} className={`modulo modulo--${cor}`} title={descricao}>
              <span className="modulo__icone"><Icone width={24} height={24} /></span>
              <span className="modulo__nome">{nome}</span>
              <span className="modulo__estado modulo__estado--pronto">Disponível</span>
              <span className="codigo-pagina modulo__codigo">{pagina}</span>
            </a>
          </li>
        ))}
      </ul>
    </div>
  )
}
