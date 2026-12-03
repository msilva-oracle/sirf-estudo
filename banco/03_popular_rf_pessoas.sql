-- =============================================================================
-- 03_popular_rf_pessoas.sql  -  Popula sirf.rf_pessoas com dados FICTÍCIOS
-- Rode depois do 01_rf_pessoas.sql.
--
--   SELECT sirf.popular_rf_pessoas();            -- 1.000 pessoas, semente 0.42
--   SELECT sirf.popular_rf_pessoas(10000);       -- 10.000 pessoas
--   SELECT sirf.popular_rf_pessoas(1000, 0.7);   -- outra semente = outros dados
--
-- Distribuição: 60% pessoa física (CPF), 25% jurídica com CNPJ só numérico,
-- 15% jurídica com CNPJ alfanumérico. Todos com dígito verificador válido.
-- A mesma semente gera sempre os mesmos dados; para rodar de novo na mesma
-- tabela, use outra semente ou limpe antes:
--   TRUNCATE sirf.rf_pessoas, sirf.rf_pessoas_historico RESTART IDENTITY;
-- =============================================================================

SET search_path TO sirf, public;

-- -----------------------------------------------------------------------------
-- Geradores de documento
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.gerar_cpf()
RETURNS text LANGUAGE plpgsql VOLATILE AS $$
DECLARE
  v_base text;
BEGIN
  LOOP
    v_base := lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    EXIT WHEN v_base !~ '^([0-9])\1{8}$';        -- evita 000000000, 111111111...
  END LOOP;
  RETURN v_base || sirf.cpf_calcula_dv(v_base);
END;
$$;

-- p_alfa = false -> CNPJ só com números
-- p_alfa = true  -> CNPJ alfanumérico (raiz com pelo menos uma letra; DVs numéricos)
CREATE OR REPLACE FUNCTION sirf.gerar_cnpj(p_alfa boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql VOLATILE AS $$
DECLARE
  c_numeros    constant text := '0123456789';
  c_alfanum    constant text := '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  v_raiz       text := '';
  v_filial     text;
  v_base       text;
BEGIN
  LOOP
    v_raiz := '';
    FOR i IN 1..8 LOOP
      IF p_alfa THEN
        v_raiz := v_raiz || substr(c_alfanum, 1 + floor(random() * 36)::int, 1);
      ELSE
        v_raiz := v_raiz || substr(c_numeros, 1 + floor(random() * 10)::int, 1);
      END IF;
    END LOOP;
    -- No alfanumérico, garante que tenha letra (senão seria só um CNPJ numérico)
    EXIT WHEN (NOT p_alfa AND v_raiz !~ '^([0-9])\1{7}$')
           OR (p_alfa AND v_raiz ~ '[A-Z]');
  END LOOP;

  -- Matriz 0001 na maioria; às vezes filial 0002..0009
  v_filial := CASE WHEN random() < 0.85 THEN '0001'
                   ELSE lpad((2 + floor(random() * 8))::int::text, 4, '0') END;

  v_base := v_raiz || v_filial;
  RETURN v_base || sirf.cnpj_calcula_dv(v_base);
END;
$$;

-- Escolhe um elemento aleatório de um array
CREATE OR REPLACE FUNCTION sirf.sorteia(p_lista text[])
RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT p_lista[1 + floor(random() * array_length(p_lista, 1))::int];
$$;

-- Telefone fictício (DDD 16), só dígitos
CREATE OR REPLACE FUNCTION sirf.gerar_telefone(p_celular boolean)
RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT '16' || CASE WHEN p_celular
                      THEN '9' || lpad((floor(random() * 100000000))::bigint::text, 8, '0')
                      ELSE '3' || lpad((floor(random() * 10000000))::bigint::text, 7, '0')
                 END;
$$;

-- -----------------------------------------------------------------------------
-- Carga principal
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sirf.popular_rf_pessoas(p_qtd int DEFAULT 1000, p_semente float8 DEFAULT 0.42)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  c_nomes text[] := ARRAY['ANA','MARIA','JOSE','JOAO','ANTONIO','FRANCISCO','CARLOS','PAULO',
    'PEDRO','LUCAS','LUIZ','MARCOS','LUIS','GABRIEL','RAFAEL','DANIEL','MARCELO','BRUNO',
    'EDUARDO','FELIPE','JULIANA','FERNANDA','PATRICIA','ALINE','SANDRA','CAMILA','AMANDA',
    'BRUNA','JESSICA','LETICIA','JULIA','LUCIANA','VANESSA','MARIANA','GABRIELA','RODRIGO',
    'RICARDO','ANDRE','SERGIO','ROBERTO','HELENA','BEATRIZ','LARISSA','VITORIA','RENATA'];
  c_sobrenomes text[] := ARRAY['SILVA','SANTOS','OLIVEIRA','SOUZA','RODRIGUES','FERREIRA','ALVES',
    'PEREIRA','LIMA','GOMES','COSTA','RIBEIRO','MARTINS','CARVALHO','ALMEIDA','LOPES','SOARES',
    'FERNANDES','VIEIRA','BARBOSA','ROCHA','DIAS','NASCIMENTO','ANDRADE','MOREIRA','NUNES',
    'MARQUES','MACHADO','MENDES','FREITAS','CARDOSO','RAMOS','GONCALVES','SANTANA','TEIXEIRA'];
  c_ramos text[] := ARRAY['COMERCIO DE ALIMENTOS','SERVICOS MEDICOS','CONSTRUTORA','TRANSPORTES',
    'TECNOLOGIA DA INFORMACAO','AUTO PECAS','MATERIAIS DE CONSTRUCAO','PADARIA E CONFEITARIA',
    'CONSULTORIA CONTABIL','ODONTOLOGIA','ENGENHARIA','IMOBILIARIA','FARMACIA','SUPERMERCADO',
    'ESCOLA DE IDIOMAS','ACADEMIA','RESTAURANTE','LAVANDERIA','GRAFICA','METALURGICA'];
  c_prefixos text[] := ARRAY['NOVA','SAO JORGE','CENTRAL','PAULISTA','BRASIL','IDEAL','UNIAO',
    'ALIANCA','PRIME','VALE','IMPERIO','ESTRELA','NORTE','REAL','VITORIA'];
  c_sufixos text[] := ARRAY['LTDA','LTDA','LTDA','ME','S/A','EPP'];
  c_portes  text[] := ARRAY['MEI','ME','EPP','DEMAIS'];
  c_estado_civil text[] := ARRAY['SOLTEIRO(A)','CASADO(A)','DIVORCIADO(A)','VIUVO(A)','UNIAO ESTAVEL'];
  c_profissoes text[] := ARRAY['PROFESSOR(A)','ENGENHEIRO(A)','MEDICO(A)','ADVOGADO(A)','COMERCIANTE',
    'APOSENTADO(A)','ANALISTA DE SISTEMAS','CONTADOR(A)','MOTORISTA','ENFERMEIRO(A)','DO LAR'];
  c_conselhos text[] := ARRAY['CRC','OAB','CREA','CRM','CRO','CAU'];
  c_ufs text[] := ARRAY['SP','SP','SP','SP','SP','SP','MG','PR','RJ','GO'];

  v_inseridos  int := 0;
  v_tentativas int := 0;
  v_sorteio    float8;
  v_alfa       boolean;
  v_primeiro   text;
  v_sobrenome  text;
  v_fantasia   text;
  v_profissao  text;
  v_conselho   text;
  v_linhas     int;
BEGIN
  PERFORM setseed(p_semente);
  -- Auditoria: as linhas ficam registradas como incluídas pela carga inicial
  PERFORM set_config('app.usuario', 'CARGA_INICIAL', true);

  WHILE v_inseridos < p_qtd LOOP
    v_tentativas := v_tentativas + 1;
    IF v_tentativas > p_qtd * 3 THEN
      RAISE EXCEPTION 'Muitos documentos repetidos. Use outra semente ou limpe a tabela antes.';
    END IF;

    v_sorteio := random();
    v_alfa := v_sorteio >= 0.85;                     -- 15% do total: CNPJ alfanumérico

    IF v_sorteio < 0.60 THEN
      -- Pessoa física
      v_primeiro  := sirf.sorteia(c_nomes);
      v_sobrenome := sirf.sorteia(c_sobrenomes);
      v_profissao := sirf.sorteia(c_profissoes);
      v_conselho  := CASE v_profissao WHEN 'ADVOGADO(A)' THEN 'OAB' WHEN 'ENGENHEIRO(A)' THEN 'CREA'
                                      WHEN 'MEDICO(A)' THEN 'CRM' WHEN 'CONTADOR(A)' THEN 'CRC' END;

      INSERT INTO sirf.rf_pessoas (
        pess_tip_pessoa, pess_nom_pessoa, pess_num_cpf,
        pess_num_rg, pess_nom_orgao, pess_nom_uf, pess_nacionalidade,
        cara_data_nascimento, cara_sexo, cara_estado_civil, cara_profissao,
        cara_email, cara_tel_celular, cara_tel_residencial,
        cara_orgao_competente, cara_nr_orgao, cara_dat_orgao,
        cara_qtd_imoveis,
        sta_ativo, sta_servidor)
      VALUES (
        'F',
        v_primeiro || ' ' || sirf.sorteia(c_sobrenomes) || ' ' || v_sobrenome,
        sirf.gerar_cpf(),
        CASE WHEN random() < 0.8 THEN lpad((floor(random() * 1000000000))::bigint::text, 9, '0') END,
        'SSP', sirf.sorteia(c_ufs), 'BRASILEIRA',
        date '1940-01-01' + floor(random() * 23000)::int,          -- de 1940 até ~2002
        sirf.sorteia(ARRAY['MASCULINO','FEMININO']),
        sirf.sorteia(c_estado_civil),
        v_profissao,
        CASE WHEN random() < 0.7
             THEN lower(v_primeiro || '.' || v_sobrenome) || (floor(random() * 100))::int || '@exemplo.com.br' END,
        CASE WHEN random() < 0.85 THEN sirf.gerar_telefone(true) END,
        CASE WHEN random() < 0.30 THEN sirf.gerar_telefone(false) END,
        v_conselho,
        CASE WHEN v_conselho IS NOT NULL THEN lpad((floor(random() * 900000) + 1000)::int::text, 6, '0') END,
        CASE WHEN v_conselho IS NOT NULL THEN date '1990-01-01' + floor(random() * 12000)::int END,
        CASE WHEN random() < 0.6 THEN floor(random() * 4)::int END,
        CASE WHEN random() < 0.92 THEN 'S' ELSE 'N' END,           -- 8% inativas
        CASE WHEN random() < 0.05 THEN 'S' ELSE 'N' END)           -- 5% servidores
      ON CONFLICT DO NOTHING;                                       -- CPF repetido: tenta de novo

    ELSE
      -- Pessoa jurídica
      v_fantasia := sirf.sorteia(c_prefixos) || ' ' || sirf.sorteia(c_ramos);

      INSERT INTO sirf.rf_pessoas (
        pess_tip_pessoa, pess_nom_pessoa, pess_nom_fantasia, pess_num_cgc,
        cara_inscr_municipal, cara_capit_social, cara_porte_empresa,
        cara_email, cara_tel_comercial, cara_tel_contato,
        cara_qtd_imoveis, cara_qtd_empresas,
        sta_ativo)
      VALUES (
        'J',
        v_fantasia || ' ' || sirf.sorteia(c_sufixos),
        v_fantasia,
        sirf.gerar_cnpj(v_alfa),
        CASE WHEN random() < 0.7 THEN lpad((floor(random() * 1000000))::int::text, 6, '0') END,
        round((1000 + random() * 999000)::numeric, 2),
        sirf.sorteia(c_portes),
        CASE WHEN random() < 0.8
             THEN 'contato' || (floor(random() * 1000))::int || '@empresa-exemplo.com.br' END,
        sirf.gerar_telefone(false),
        CASE WHEN random() < 0.5 THEN sirf.gerar_telefone(true) END,
        CASE WHEN random() < 0.4 THEN floor(random() * 3)::int END,
        CASE WHEN random() < 0.2 THEN 1 + floor(random() * 3)::int END,
        CASE WHEN random() < 0.90 THEN 'S' ELSE 'N' END)           -- 10% inativas
      ON CONFLICT DO NOTHING;
    END IF;

    GET DIAGNOSTICS v_linhas = ROW_COUNT;
    v_inseridos := v_inseridos + v_linhas;
  END LOOP;

  RETURN format('%s pessoas inseridas (%s tentativas).', v_inseridos, v_tentativas);
END;
$$;

-- -----------------------------------------------------------------------------
-- Casos fixos de teste, com documentos conhecidos.
-- 12.ABC.345/01DE-35 é o exemplo de CNPJ alfanumérico divulgado pela Receita.
-- -----------------------------------------------------------------------------
DO $$ BEGIN PERFORM set_config('app.usuario', 'CARGA_INICIAL', false); END $$;

INSERT INTO sirf.rf_pessoas (pess_tip_pessoa, pess_nom_pessoa, pess_num_cpf)
VALUES ('F', 'TESTE PESSOA FISICA', '52998224725')
ON CONFLICT DO NOTHING;

INSERT INTO sirf.rf_pessoas (pess_tip_pessoa, pess_nom_pessoa, pess_nom_fantasia, pess_num_cgc)
VALUES ('J', 'TESTE EMPRESA NUMERICA LTDA', 'TESTE NUMERICA', '11222333000181'),
       ('J', 'TESTE EMPRESA ALFANUMERICA LTDA', 'TESTE ALFA', '12ABC34501DE35')
ON CONFLICT DO NOTHING;

-- Carga aleatória
SELECT sirf.popular_rf_pessoas();

DO $$ BEGIN PERFORM set_config('app.usuario', '', false); END $$;

-- -----------------------------------------------------------------------------
-- Conferência
-- -----------------------------------------------------------------------------
SELECT CASE
         WHEN pess_num_cpf IS NOT NULL         THEN 'PF - CPF'
         WHEN pess_num_cgc ~ '^[0-9]{14}$'     THEN 'PJ - CNPJ numérico'
         ELSE                                       'PJ - CNPJ alfanumérico'
       END                                          AS grupo,
       count(*)                                     AS qtd,
       count(*) FILTER (WHERE sta_ativo = 'N')      AS inativas
  FROM sirf.rf_pessoas
 GROUP BY 1
 ORDER BY 1;
