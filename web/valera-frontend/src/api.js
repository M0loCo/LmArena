import { clearSession, getToken } from './auth'

const BASE = '/api/valera'

async function request(url, options = {}) {
  const headers = { ...options.headers }
  const token = getToken()
  if (token) headers.Authorization = `Bearer ${token}`

  let res
  try {
    res = await fetch(url, { ...options, headers })
  } catch {
    throw new Error('Нет связи с сервером. Запущен ли backend?')
  }

  const text = await res.text()
  let data = null
  if (text) {
    try { data = JSON.parse(text) } catch { data = text }
  }

  if (!res.ok) {
    let msg = `Ошибка (${res.status})`
    if (res.status === 404) msg = 'Валера не найден'
    else if (typeof data === 'string') msg = data
    else if (data?.errors) msg = Object.values(data.errors).flat().join('; ')
    else if (res.status === 401) msg = 'Требуется вход'
    else if (res.status === 403) msg = 'Нет доступа'

    if (res.status === 401 && token) clearSession()

    const error = new Error(msg)
    error.status = res.status
    throw error
  }
  return data
}

const json = (body) => ({
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(body),
})

export const login = (dto) => request('/api/auth/login', { method: 'POST', ...json(dto) })
export const register = (dto) => request('/api/auth/register', { method: 'POST', ...json(dto) })

export const getAll = () => request(BASE)
export const getMine = () => request(`${BASE}/my`)
export const getById = (id) => request(`${BASE}/${id}`)
export const create = (dto) => request(BASE, { method: 'POST', ...json(dto) })
export const remove = (id) => request(`${BASE}/${id}`, { method: 'DELETE' })
export const doAction = (id, action) =>
  request(`${BASE}/${id}/actions/${action}`, { method: 'POST' })
