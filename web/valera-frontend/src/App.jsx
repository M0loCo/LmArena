import { Link, Route, Routes } from 'react-router-dom'
import ValeraList from './components/ValeraList'
import ValeraStats from './components/ValeraStats'

export default function App() {
  return (
    <>
      <nav className="navbar navbar-dark bg-dark mb-4">
        <div className="container">
          <Link className="navbar-brand" to="/">🍺 Маргинал Валера</Link>
        </div>
      </nav>
      <div className="container pb-5">
        <Routes>
          <Route path="/" element={<ValeraList />} />
          <Route path="/valera/:id" element={<ValeraStats />} />
          <Route path="*" element={<div className="alert alert-warning">Страница не найдена</div>} />
        </Routes>
      </div>
    </>
  )
}
