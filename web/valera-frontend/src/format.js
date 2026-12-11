export const formatMoney = (n) => (n < 0 ? `−$${Math.abs(n)}` : `$${n}`)

export const displayName = (v) => v.name?.trim() || 'Без имени'
