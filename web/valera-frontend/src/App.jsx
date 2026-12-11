import { Link, Route, Routes, useNavigate } from 'react-router-dom'
import ValeraList from './components/ValeraList'
import ValeraStats from './components/ValeraStats'
import AuthPage from './components/AuthPage'
import RequireAuth from './components/RequireAuth'
import { clearSession, isLoggedIn } from './auth'

export default function App() {
  const navigate = useNavigate()

  function handleLogout() {
    clearSession()
    navigate('/login')
  }

  return (
    <>
      <nav className="navbar navbar-dark bg-dark mb-4">
        <div className="container d-flex justify-content-between align-items-center">
          <Link className="navbar-brand mb-0" to="/">Маргинал Валера</Link>
          {isLoggedIn() ? (
            <button className="btn btn-outline-light btn-sm" onClick={handleLogout}>
              Выйти
            </button>
          ) : (
            <div className="d-flex gap-2">
              <Link className="btn btn-outline-light btn-sm" to="/login">Вход</Link>
              <Link className="btn btn-success btn-sm" to="/register">Регистрация</Link>
            </div>
          )}
        </div>
      </nav>
      <div className="container pb-5">
        <Routes>
          <Route path="/login" element={<AuthPage mode="login" />} />
          <Route path="/register" element={<AuthPage mode="register" />} />
          <Route path="/" element={<RequireAuth><ValeraList /></RequireAuth>} />
          <Route path="/valera/:id" element={<RequireAuth><ValeraStats /></RequireAuth>} />
          <Route path="*" element={<div className="alert alert-warning">Страница не найдена</div>} />
        </Routes>
      </div>
    </>
  )
}
