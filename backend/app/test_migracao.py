from datetime import datetime

from app.documentos import cpf_calcula_dv
from app.migracao_pessoas import COLUNAS, Documentos, transformar


def _linha(**campos):
    """Simula uma linha vinda do Oracle (colunas em maiúsculas)."""
    base = {c.upper(): None for c in COLUNAS}
    base.update({"ID": 10, "PESS_NOM_PESSOA": "MARIA SILVA", "PESS_TIP_PESSOA": "F"})
    base.update({k.upper(): v for k, v in campos.items()})
    return base


def test_cpf_number_ganha_zeros_a_esquerda():
    cpf = "012345678" + cpf_calcula_dv("012345678")
    dados, pend = transformar(_linha(pess_num_cpf=cpf.lstrip("0")), Documentos())  # como vem do NUMBER
    assert dados["pess_num_cpf"] == cpf and pend == []
    dados, pend = transformar(_linha(pess_num_cpf="52998224725"), Documentos())
    assert dados["pess_num_cpf"] == "52998224725" and pend == []


def test_cpf_invalido_vira_pendencia_e_pessoa_entra():
    dados, pend = transformar(_linha(pess_num_cpf="52998224724"), Documentos())
    assert dados["pess_num_cpf"] is None
    assert dados["pess_nom_pessoa"] == "MARIA SILVA"
    assert pend == [("pess_num_cpf", "52998224724", "CPF com dígito verificador inválido")]


def test_cpf_duplicado():
    vistos = Documentos()
    transformar(_linha(id=1, pess_num_cpf="52998224725"), vistos)
    dados, pend = transformar(_linha(id=2, pess_num_cpf="52998224725"), vistos)
    assert dados["pess_num_cpf"] is None
    assert "duplicado" in pend[0][2] and "pessoa 1" in pend[0][2]


def test_cnpj_alfanumerico_e_numerico_sem_zeros():
    dados, pend = transformar(_linha(pess_tip_pessoa="J", pess_num_cgc="12.abc.345/01de-35"), Documentos())
    assert dados["pess_num_cgc"] == "12ABC34501DE35" and pend == []
    dados, _ = transformar(_linha(pess_tip_pessoa="J", pess_num_cgc="11222333000181"), Documentos())
    assert dados["pess_num_cgc"] == "11222333000181"


def test_documento_do_tipo_errado_e_tipo_deduzido():
    dados, pend = transformar(_linha(pess_num_cpf="52998224725", pess_num_cgc="11222333000181"), Documentos())
    assert dados["pess_num_cgc"] is None and pend[0][2] == "Pessoa física com CNPJ"
    dados, pend = transformar(_linha(pess_tip_pessoa=None, pess_num_cgc="11222333000181"), Documentos())
    assert dados["pess_tip_pessoa"] == "J"


def test_sem_documento_e_sem_nome():
    dados, pend = transformar(_linha(pess_nom_pessoa=None), Documentos())
    motivos = [p[2] for p in pend]
    assert dados["pess_nom_pessoa"] == "(SEM NOME NO SISTEMA ANTIGO)"
    assert "Pessoa física sem CPF" in motivos


def test_campos_diversos():
    dados, pend = transformar(_linha(
        pess_num_cpf="52998224725", cara_tel_celular="(16) 99123-4567", cara_email="Errado@",
        sta_ativo=None, sta_servidor="x", pess_nom_uf="zz", cara_qtd_imoveis="3 imoveis",
        cara_data_nascimento=datetime(1980, 5, 1, 0, 0), cara_capit_social="1234.567",
    ), Documentos())
    assert dados["cara_tel_celular"] == "16991234567"
    assert dados["cara_email"] is None
    assert dados["sta_ativo"] == "S"
    assert dados["sta_servidor"] is None
    assert dados["pess_nom_uf"] is None
    assert dados["cara_qtd_imoveis"] is None
    assert str(dados["cara_data_nascimento"]) == "1980-05-01"
    assert str(dados["cara_capit_social"]) == "1234.57"
    assert {p[0] for p in pend} == {"cara_email", "sta_servidor", "pess_nom_uf", "cara_qtd_imoveis"}


def test_preserva_auditoria_do_oracle():
    quando = datetime(2015, 3, 10, 14, 30)
    dados, _ = transformar(_linha(pess_num_cpf="52998224725", cara_nom_usuario_inclusao="SIDNEI",
                                  cara_dat_inclusao=quando), Documentos())
    assert dados["cara_nom_usuario_inclusao"] == "SIDNEI" and dados["cara_dat_inclusao"] == quando


def test_consulta_ignora_colunas_que_nao_existem():
    from app.migracao_pessoas import colunas_conhecidas, consulta_oracle
    sql = consulta_oracle("SIRF_CIDADE", colunas_conhecidas() - {"PESS_NUM_CGC_OLD", "CARA_EMAIL"})
    assert "PESS_NUM_CGC_OLD" not in sql
    assert "PESS_EMAIL CARA_EMAIL" in sql
    assert "COALESCE(TRIM(TO_CHAR(PESS_NUM_CGC)), TRIM(TO_CHAR(PESS_NUM_CGC_NEW))) PESS_NUM_CGC" in sql


def test_consulta_coluna_sem_origem_vira_null():
    from app.migracao_pessoas import consulta_oracle
    sql = consulta_oracle("SIRF_CIDADE", {"ID", "PESS_NOM_PESSOA"})
    assert "NULL CARA_EMAIL" in sql and "PESS_NOM_PESSOA PESS_NOM_PESSOA" in sql
