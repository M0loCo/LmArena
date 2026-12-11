import { useState } from 'react'
import { Link, Navigate, useNavigate } from 'react-router-dom'
import { login, register } from '../api'
import { isLoggedIn, saveSession } from '../auth'

export default function AuthPage({ mode }) {
  const navigate = useNavigate()
  const isLogin = mode === 'login'
  const [form, setForm] = useState({ email: '', password: '', username: '' })
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  if (isLoggedIn()) return <Navigate to="/" replace />

  async function handleSubmit(e) {
    e.preventDefault()
    setError('')
    setBusy(true)
    try {
      if (isLogin) {
        const response = await login({ email: form.email, password: form.password })
        saveSession(response)
        navigate('/')
      } else {
        await register({
          email: form.email,
          password: form.password,
          username: form.username,
        })
        navigate('/login')
      }
    } catch (err) {
      setError(err.message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="row justify-content-center">
      <div className="col-md-6 col-lg-5">
        <div className="card shadow-sm">
          <div className="card-header fw-bold">
            {isLogin ? 'Вход' : 'Регистрация'}
          </div>
          <div className="card-body">
            {error && <div className="alert alert-danger py-2">{error}</div>}

            <form onSubmit={handleSubmit}>
              {!isLogin && (
                <div className="mb-3">
                  <label className="form-label">Имя</label>
                  <input
                    className="form-control"
                    maxLength={50}
                    value={form.username}
                    onChange={(e) => setForm({ ...form, username: e.target.value })}
                    required
                  />
                </div>
              )}

              <div className="mb-3">
                <label className="form-label">Email</label>
                <input
                  type="email"
                  className="form-control"
                  value={form.email}
                  onChange={(e) => setForm({ ...form, email: e.target.value })}
                  required
                />
              </div>

              <div className="mb-3">
                <label className="form-label">Пароль</label>
                <input
                  type="password"
                  className="form-control"
                  minLength={6}
                  value={form.password}
                  onChange={(e) => setForm({ ...form, password: e.target.value })}
                  required
                />
              </div>

              <button className="btn btn-success w-100" disabled={busy}>
                {isLogin ? 'Войти' : 'Зарегистрироваться'}
              </button>
            </form>

            <div className="mt-3 text-center">
              {isLogin ? (
                <span>
                  Нет аккаунта? <Link to="/register">Регистрация</Link>
                </span>
              ) : (
                <span>
                  Уже есть аккаунт? <Link to="/login">Вход</Link>
                </span>
              )}
            </div>
          </div>
        </div>
      </div>
    </div>
  )
}
