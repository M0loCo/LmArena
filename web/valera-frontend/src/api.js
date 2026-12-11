const BASE = '/api/valera'

async function request(url, options) {
  let res
  try {
    res = await fetch(url, options)
  } catch {
    throw new Error('Нет связи с сервером. Запущен ли backend?')
  }

  const text = await res.text()
  let data = null
  if (text) {
    try { data = JSON.parse(text) } catch { data = text }
  }

  if (!res.ok) {
    let msg = `Ошибка сервера (${res.status})`
    if (res.status === 404) msg = 'Валера не найден'
    else if (typeof data === 'string') msg = data
    else if (data?.errors) msg = Object.values(data.errors).flat().join('; ')
    else if (data?.title) msg = data.title
    throw new Error(msg)
  }
  return data
}

export const getAll = () => request(BASE)
export const getById = (id) => request(`${BASE}/${id}`)
export const create = (dto) =>
  request(BASE, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(dto),
  })
export const remove = (id) => request(`${BASE}/${id}`, { method: 'DELETE' })
export const doAction = (id, action) =>
  request(`${BASE}/${id}/actions/${action}`, { method: 'POST' })
