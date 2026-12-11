import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { create, getAll, getMine, remove } from '../api'
import { isAdmin } from '../auth'

const EMPTY_FORM = { name: '', health: 100, mana: 0, cheerfulness: 0, fatigue: 0, money: 0 }

const FIELDS = [
  { key: 'health', label: 'Здоровье', min: 0, max: 100 },
  { key: 'mana', label: 'Алкоголь', min: 0, max: 100 },
  { key: 'cheerfulness', label: 'Жизнерадостность', min: -10, max: 10 },
  { key: 'fatigue', label: 'Усталость', min: 0, max: 100 },
  { key: 'money', label: 'Деньги ($)', min: null, max: null },
]

export default function ValeraList() {
  const navigate = useNavigate()
  const admin = isAdmin()
  const [scope, setScope] = useState(admin ? 'all' : 'mine')
  const [valeras, setValeras] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [search, setSearch] = useState('')
  const [showForm, setShowForm] = useState(false)
  const [form, setForm] = useState(EMPTY_FORM)
  const [formError, setFormError] = useState('')
  const [saving, setSaving] = useState(false)

  async function load() {
    try {
      const list = scope === 'all' && admin ? await getAll() : await getMine()
      setValeras(list)
      setError('')
    } catch (e) {
      if (e.status === 401) {
        navigate('/login')
        return
      }
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    load()
  }, [scope])

  const q = search.trim().toLowerCase()
  const filtered = valeras.filter((v) => (v.name || '').toLowerCase().includes(q))

  function openForm() {
    setForm(EMPTY_FORM)
    setFormError('')
    setShowForm(true)
  }

  async function handleSubmit(e) {
    e.preventDefault()
    setFormError('')
    setSaving(true)
    try {
      await create({
        name: form.name,
        health: Number(form.health),
        mana: Number(form.mana),
        cheerfulness: Number(form.cheerfulness),
        fatigue: Number(form.fatigue),
        money: Number(form.money),
      })
      setShowForm(false)
      await load()
    } catch (err) {
      if (err.status === 401) {
        navigate('/login')
        return
      }
      setFormError(err.message)
    } finally {
      setSaving(false)
    }
  }

  async function handleDelete(e, v) {
    e.stopPropagation()
    try {
      await remove(v.id)
      await load()
    } catch (err) {
      if (err.status === 401) {
        navigate('/login')
        return
      }
      setError(err.message)
    }
  }

  return (
    <>
      <div className="d-flex flex-wrap gap-2 justify-content-between align-items-center mb-4">
        <div className="d-flex align-items-center gap-3">
          <h2 className="m-0">Список Валер</h2>
          {admin && (
            <div className="btn-group">
              <button
                className={`btn btn-outline-secondary btn-sm ${scope === 'mine' ? 'active' : ''}`}
                onClick={() => setScope('mine')}
              >
                Мои
              </button>
              <button
                className={`btn btn-outline-secondary btn-sm ${scope === 'all' ? 'active' : ''}`}
                onClick={() => setScope('all')}
              >
                Все
              </button>
            </div>
          )}
        </div>
        <button className="btn btn-success" onClick={openForm}>Создать Валеру</button>
      </div>

      <input
        className="form-control mb-4"
        placeholder="Поиск по имени..."
        value={search}
        onChange={(e) => setSearch(e.target.value)}
      />

      {error && <div className="alert alert-danger">{error}</div>}

      {loading ? (
        <div className="text-center py-5"><div className="spinner-border" /></div>
      ) : filtered.length === 0 ? (
        <div className="text-center text-muted py-5">
          {valeras.length === 0 ? 'Валер пока нет' : 'Ничего не найдено'}
        </div>
      ) : (
        <div className="row g-3">
          {filtered.map((v) => (
            <div className="col-sm-6 col-lg-4" key={v.id}>
              <div
                className="card h-100 shadow-sm"
                role="button"
                style={{ cursor: 'pointer' }}
                onClick={() => navigate(`/valera/${v.id}`)}
              >
                <div className="card-body d-flex justify-content-between align-items-center">
                  <h5 className="card-title m-0">{v.name || 'Без имени'}</h5>
                  <button
                    className="btn btn-sm btn-outline-danger"
                    onClick={(e) => handleDelete(e, v)}
                  >
                    Удалить
                  </button>
                </div>
              </div>
            </div>
          ))}
        </div>
      )}

      {showForm && (
        <div className="modal d-block" style={{ background: 'rgba(0,0,0,.5)' }}>
          <div className="modal-dialog modal-dialog-centered">
            <form className="modal-content" onSubmit={handleSubmit}>
              <div className="modal-header">
                <h5 className="modal-title">Новый Валера</h5>
                <button type="button" className="btn-close" onClick={() => setShowForm(false)} />
              </div>
              <div className="modal-body">
                {formError && <div className="alert alert-danger py-2">{formError}</div>}

                <div className="mb-3">
                  <label className="form-label">Имя</label>
                  <input
                    className="form-control"
                    maxLength={50}
                    autoFocus
                    value={form.name}
                    onChange={(e) => setForm({ ...form, name: e.target.value })}
                  />
                </div>

                <div className="row g-3">
                  {FIELDS.map((f) => (
                    <div className="col-6" key={f.key}>
                      <label className="form-label">{f.label}</label>
                      <input
                        type="number"
                        className="form-control"
                        min={f.min ?? undefined}
                        max={f.max ?? undefined}
                        value={form[f.key]}
                        onChange={(e) => setForm({ ...form, [f.key]: e.target.value })}
                      />
                    </div>
                  ))}
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" className="btn btn-secondary" onClick={() => setShowForm(false)}>
                  Отмена
                </button>
                <button type="submit" className="btn btn-success" disabled={saving}>
                  {saving ? 'Создаю...' : 'Создать'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </>
  )
}
