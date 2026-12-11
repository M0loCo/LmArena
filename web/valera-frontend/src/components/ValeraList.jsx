import { useEffect, useMemo, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { create, getAll, remove } from '../api'
import { displayName, formatMoney } from '../format'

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
      setValeras(await getAll())
      setError('')
    } catch (e) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    load()
  }, [])

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase()
    return valeras.filter((v) => (v.name || '').toLowerCase().includes(q))
  }, [valeras, search])

  function openForm() {
    setForm(EMPTY_FORM)
    setFormError('')
    setShowForm(true)
  }

  async function handleSubmit(e) {
    e.preventDefault()
    setFormError('')

    if (!form.name.trim()) return setFormError('Введите имя')

    const payload = { name: form.name.trim() }
    for (const f of FIELDS) {
      const raw = form[f.key]
      const n = Number(raw)
      if (raw === '' || Number.isNaN(n)) return setFormError(`${f.label}: введите число`)
      if (f.min !== null && (!Number.isInteger(n) || n < f.min || n > f.max))
        return setFormError(`${f.label}: целое число от ${f.min} до ${f.max}`)
      payload[f.key] = n
    }

    setSaving(true)
    try {
      await create(payload)
      setShowForm(false)
      await load()
    } catch (err) {
      setFormError(err.message)
    } finally {
      setSaving(false)
    }
  }

  async function handleDelete(e, v) {
    e.stopPropagation()
    if (!window.confirm(`Удалить «${displayName(v)}»?`)) return
    try {
      await remove(v.id)
      await load()
    } catch (err) {
      setError(err.message)
    }
  }

  return (
    <>
      <div className="d-flex flex-wrap gap-2 justify-content-between align-items-center mb-4">
        <h2 className="m-0">Список Валер</h2>
        <button className="btn btn-success" onClick={openForm}>➕ Создать Валеру</button>
      </div>

      <input
        className="form-control mb-4"
        placeholder="🔍 Поиск по имени..."
        value={search}
        onChange={(e) => setSearch(e.target.value)}
      />

      {error && <div className="alert alert-danger">{error}</div>}

      {loading ? (
        <div className="text-center py-5"><div className="spinner-border" /></div>
      ) : filtered.length === 0 ? (
        <div className="text-center text-muted py-5">
          {valeras.length === 0 ? 'Валер пока нет — создай первого!' : 'Ничего не найдено'}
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
                <div className="card-body">
                  <div className="d-flex justify-content-between align-items-start">
                    <h5 className={`card-title ${v.name ? '' : 'text-muted fst-italic'}`}>
                      {displayName(v)}
                    </h5>
                    <button
                      className="btn btn-sm btn-outline-danger"
                      title="Удалить"
                      onClick={(e) => handleDelete(e, v)}
                    >
                      🗑
                    </button>
                  </div>
                  <div className="d-flex flex-wrap gap-2 mt-2">
                    <span className="badge text-bg-success">❤️ {v.health}</span>
                    <span className="badge text-bg-info">🍷 {v.mana}</span>
                    <span className="badge text-bg-warning">🥱 {v.fatigue}</span>
                    <span className={`badge ${v.money < 0 ? 'text-bg-danger' : 'text-bg-secondary'}`}>
                      💰 {formatMoney(v.money)}
                    </span>
                  </div>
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
                      <label className="form-label">
                        {f.label}
                        {f.min !== null && <span className="text-muted small"> ({f.min}…{f.max})</span>}
                      </label>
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
