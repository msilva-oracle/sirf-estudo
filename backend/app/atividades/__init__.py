"""Cadastro de atividades do mobiliário (páginas RF00160 e RF00161 do APEX).

Cada módulo do sistema fica num pacote próprio, com as mesmas quatro camadas
do cadastro de Pessoas:

    esquemas.py     contrato com a tela (tipos e tamanhos)
    regras.py       regras de negócio puras, sem banco (testadas em tests/test_atividades.py)
    repositorio.py  todo o SQL
    servico.py      casos de uso: juntam regras e repositório
    rotas.py        endpoints HTTP (FastAPI), ligados no main.py com include_router
"""
