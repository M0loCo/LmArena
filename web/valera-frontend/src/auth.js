const TOKEN_KEY = 'valera_token'
const ROLE_KEY = 'valera_role'

export function saveSession(response) {
  localStorage.setItem(TOKEN_KEY, response.token)
  localStorage.setItem(ROLE_KEY, response.role)
}

export function getToken() {
  return localStorage.getItem(TOKEN_KEY)
}

export function isLoggedIn() {
  return !!getToken()
}

export function isAdmin() {
  return localStorage.getItem(ROLE_KEY) === 'Admin'
}

export function clearSession() {
  localStorage.removeItem(TOKEN_KEY)
  localStorage.removeItem(ROLE_KEY)
}
