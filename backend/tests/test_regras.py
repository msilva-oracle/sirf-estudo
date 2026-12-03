from datetime import date, timedelta

from app import documentos, regras, seguranca


def _pf(**extra):
    return {"pess_tip_pessoa": "F", "pess_nom_pessoa": "maria da silva", "pess_num_cpf": "529.982.247-25", **extra}


def _pj(**extra):
    return {"pess_tip_pessoa": "J", "pess_nom_pessoa": "empresa teste ltda",
            "pess_num_cgc": "12.abc.345/01de-35", **extra}


def test_pessoa_fisica_normalizada():
    dados, erros = regras.preparar(_pf(cara_tel_celular="(16) 99123-4567", cara_email="Maria@Exemplo.com",
                                       pess_nom_orgao="ssp"))
    assert erros == {}
    assert dados["pess_nom_pessoa"] == "MARIA DA SILVA"     # TRATA CAMPOS
    assert dados["pess_nom_orgao"] == "SSP"
    assert dados["pess_num_cpf"] == "52998224725"
    assert dados["cara_tel_celular"] == "16991234567"
    assert dados["cara_email"] == "maria@exemplo.com"


def test_pessoa_juridica_alfanumerica():
    dados, erros = regras.preparar(_pj())
    assert erros == {}
    assert dados["pess_num_cgc"] == "12ABC34501DE35"


def test_documento_do_outro_tipo_e_descartado():
    dados, _ = regras.preparar(_pf(pess_num_cgc="11222333000181"))
    assert dados["pess_num_cgc"] is None
    dados, _ = regras.preparar(_pj(pess_num_cpf="52998224725"))
    assert dados["pess_num_cpf"] is None


def test_obrigatorios_com_as_mensagens_do_apex():
    _, erros = regras.preparar({"pess_tip_pessoa": "J"})
    assert erros["pess_num_cgc"] == "CNPJ obrigatório para pessoa jurídica."
    assert "pess_nom_pessoa" in erros
    _, erros = regras.preparar({"pess_tip_pessoa": "F", "pess_nom_pessoa": "X"})
    assert erros["pess_num_cpf"] == "CPF obrigatório para pessoa física."
    _, erros = regras.preparar({})
    assert "pess_tip_pessoa" in erros


def test_digito_conferido_no_servidor():
    _, erros = regras.preparar(_pf(pess_num_cpf="529.982.247-24"))
    assert "pess_num_cpf" in erros
    _, erros = regras.preparar(_pj(pess_num_cgc="12.ABC.345/01DE-36"))
    assert "pess_num_cgc" in erros


def test_outros_campos():
    _, erros = regras.preparar(_pf(cara_tel_residencial="3371", cara_email="sem-arroba", pess_nom_uf="XX",
                                   sta_servidor="T", cara_qtd_imoveis=-1,
                                   cara_dat_orgao=date.today() + timedelta(days=1)))
    assert set(erros) == {"cara_tel_residencial", "cara_email", "pess_nom_uf", "sta_servidor",
                          "cara_qtd_imoveis", "cara_dat_orgao"}


def test_filtros_da_pesquisa():
    filtros, erros = regras.preparar_filtros(None, " maria ", "529.982.247-25", None)
    assert erros == {}
    assert filtros == {"nome": "maria", "cpf": "52998224725"}

    filtros, erros = regras.preparar_filtros(None, None, None, "12.abc.345/01de-35")
    assert filtros == {"cnpj": "12ABC34501DE35"}

    # CNPJ numérico digitado sem os zeros à esquerda (LPAD da consulta do APEX)
    completo = "012345670001" + documentos.cnpj_calcula_dv("012345670001")
    filtros, erros = regras.preparar_filtros(None, None, None, completo.lstrip("0"))
    assert erros == {} and filtros == {"cnpj": completo}

    _, erros = regras.preparar_filtros(None, None, "111.111.111-11", "11.222.333/0001-80")
    assert set(erros) == {"cpf", "cnpj"}


def test_senha():
    guardado = seguranca.gerar_hash_senha("Sirf@2026")
    assert guardado.startswith("pbkdf2_sha256$600000$")
    assert seguranca.conferir_senha("Sirf@2026", guardado)
    assert not seguranca.conferir_senha("sirf@2026", guardado)
    assert not seguranca.conferir_senha("Sirf@2026", "lixo")
    assert len(seguranca.hash_token(seguranca.novo_token())) == 64
