// Mesmas regras do backend (app/documentos.py) e do Postgres (sirf.cpf_valido / sirf.cnpj_valido).
// Na tela, servem para avisar o usuário enquanto ele digita. Quem decide de verdade é a API.

export function normalizar(valor) {
  return (valor || '').replace(/[^0-9A-Za-z]/g, '').toUpperCase()
}

function digito(soma) {
  const resto = soma % 11
  return resto < 2 ? 0 : 11 - resto
}

export function cpfValido(valor) {
  const cpf = normalizar(valor)
  if (!/^\d{11}$/.test(cpf) || /^(\d)\1{10}$/.test(cpf)) return false
  const nums = [...cpf].map(Number)
  const dv1 = digito(nums.slice(0, 9).reduce((s, n, i) => s + n * (10 - i), 0))
  const dv2 = digito(nums.slice(0, 9).reduce((s, n, i) => s + n * (11 - i), 0) + dv1 * 2)
  return nums[9] === dv1 && nums[10] === dv2
}

// CNPJ alfanumérico: cada caractere vale o código ASCII menos 48 (A = 17 ... Z = 42)
const PESOS1 = [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]
const PESOS2 = [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]

export function cnpjValido(valor) {
  const cnpj = normalizar(valor)
  if (!/^[0-9A-Z]{12}\d{2}$/.test(cnpj) || /^(\d)\1{13}$/.test(cnpj)) return false
  const vals = [...cnpj].map((c) => c.charCodeAt(0) - 48)
  const dv1 = digito(PESOS1.reduce((s, p, i) => s + vals[i] * p, 0))
  const dv2 = digito(PESOS2.reduce((s, p, i) => s + (i < 12 ? vals[i] : dv1) * p, 0))
  return vals[12] === dv1 && vals[13] === dv2
}

export function cnpjAlfanumerico(valor) {
  return /[A-Z]/.test(normalizar(valor))
}

export function formatar(valor) {
  const doc = normalizar(valor)
  if (doc.length === 11) return doc.replace(/^(.{3})(.{3})(.{3})(.{2})$/, '$1.$2.$3-$4')
  if (doc.length === 14) return doc.replace(/^(.{2})(.{3})(.{3})(.{4})(.{2})$/, '$1.$2.$3/$4-$5')
  return valor || ''
}

// Máscaras aplicadas enquanto o usuário digita
export function mascaraCpf(valor) {
  const v = (valor || '').replace(/\D/g, '').slice(0, 11)
  if (v.length > 9) return v.replace(/^(\d{3})(\d{3})(\d{3})(\d*)$/, '$1.$2.$3-$4')
  if (v.length > 6) return v.replace(/^(\d{3})(\d{3})(\d*)$/, '$1.$2.$3')
  if (v.length > 3) return v.replace(/^(\d{3})(\d*)$/, '$1.$2')
  return v
}

// Mesmo comportamento da máscara da página RF00016 do APEX
export function mascaraCnpj(valor) {
  const v = normalizar(valor).slice(0, 14)
  if (v.length > 12) return v.replace(/^(.{2})(.{3})(.{3})(.{4})(.*)$/, '$1.$2.$3/$4-$5')
  if (v.length > 8) return v.replace(/^(.{2})(.{3})(.{3})(.*)$/, '$1.$2.$3/$4')
  if (v.length > 5) return v.replace(/^(.{2})(.{3})(.*)$/, '$1.$2.$3')
  if (v.length > 2) return v.replace(/^(.{2})(.*)$/, '$1.$2')
  return v
}

export function mascaraTelefone(valor) {
  const v = (valor || '').replace(/\D/g, '').slice(0, 11)
  if (v.length > 10) return v.replace(/^(\d{2})(\d{5})(\d*)$/, '($1) $2-$3')
  if (v.length > 6) return v.replace(/^(\d{2})(\d{4})(\d*)$/, '($1) $2-$3')
  if (v.length > 2) return v.replace(/^(\d{2})(\d*)$/, '($1) $2')
  return v
}
