"""Atendimento ao contribuinte (páginas RF00220, RF00221 e RF00115 do APEX).

    RF00220  pesquisa do contribuinte (cadastro, nome, CPF/CNPJ, lançamento)
    RF00221  débitos do contribuinte, por lançamento, calculados numa data
    RF00115  detalhe de um lançamento: parcelas, rubricas, pagamentos e origens

Mesmas camadas dos outros módulos:

    esquemas.py     contrato com a tela
    regras.py       regras puras, sem banco (testadas em tests/test_atendimento.py)
    repositorio.py  todo o SQL
    servico.py      casos de uso
    extrato.py      extrato de débitos em PDF (substitui o Jasper RF0022103)
    rotas.py        endpoints HTTP

O cálculo de correção, multa e juros continua no banco (sirf_financeiro.debitos,
porte da PKG_OPERACOES). O Python só filtra, agrupa e soma o que o banco devolve.
"""
