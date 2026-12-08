"""Converte o spool do SQL Developer (INSERT do Oracle) para INSERT do PostgreSQL."""
import re, sys
src, dst, schema = sys.argv[1], sys.argv[2], sys.argv[3]
txt = open(src, encoding='utf-8').read().replace('\r\n', '\n')
out = [f"SET search_path TO {schema}, public;", "BEGIN;"]
buf = None
for line in txt.split('\n'):
    if buf is None:
        if not line.lower().startswith('insert into'):
            continue
        buf = line
    else:
        buf += '\n' + line
    # instrução completa: termina com ");" fora de string
    if buf.rstrip().endswith(');') and buf.count("'") % 2 == 0:
        s = buf
        s = re.sub(r'(?i)^insert into (\w+)', lambda m: f'INSERT INTO {schema}.{m.group(1).lower()}', s)
        s = re.sub(r"to_date\(('[^']*'),'YYYY-MM-DD HH24:MI:SS'\)", r"to_timestamp(\1,'YYYY-MM-DD HH24:MI:SS')", s)
        s = s.replace('EMPTY_CLOB()', "''")
        out.append(s)
        buf = None
# ordem das chaves estrangeiras
ordem = ['rf_parametro_sirf', 'rf_parcela_status', 'rf_rubricas', 'rf_rubricas_det', 'rf_tipo_tributo',
         'rf_encargos', 'rf_indice_correcao', 'rf_indice_selic', 'rf_dias_nao_uteis', 'rf_ppi', 'rf_ppi_detalhes']
def chave(stmt):
    t = stmt.split('.', 1)[1].split(' ', 1)[0]
    return ordem.index(t) if t in ordem else len(ordem)
corpo = sorted(out[2:], key=chave)
out = out[:2] + corpo
out.append("COMMIT;")
open(dst, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
print(len(out) - 3, 'inserts')
