import { useCallback, useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { doAction, getById } from '../api'
import { ACTIONS } from '../actions'
import { displayName, formatMoney } from '../format'
import StatBar from './StatBar'

const healthVariant = (v) => (v > 60 ? 'success' : v > 30 ? 'warning' : 'danger')
const alcoholVariant = (v) => (v >= 80 ? 'danger' : v >= 50 ? 'warning' : 'info')
const fatigueVariant = (v) => (v < 10 ? 'success' : v < 70 ? 'warning' : 'danger')
const moodVariant = (v) => (v > 0 ? 'success' : v === 0 ? 'secondary' : 'danger')

export default function ValeraStats() {
  const { id } = useParams()
  const [valera, setValera] = useState(null)
  const [loading, setLoading] = useState(true)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState(null)

  const load = useCallback(async () => {
    try {
      setValera(await getById(id))
      setError('')
    } catch (e) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }, [id])

  useEffect(() => {
    load()
  }, [load])

  async function handleAction(action) {
    setBusy(true)
    setNotice(null)
    try {
      await doAction(id, action.key)
      setNotice({ type: 'success', text: `${action.icon} ${action.label} — выполнено` })
    } catch (e) {
      setNotice({ type: 'danger', text: e.message })
    } finally {
      await load()
      setBusy(false)
    }
  }

  if (loading) return <div className="text-center py-5"><div className="spinner-border" /></div>

  if (error && !valera) {
    return (
      <>
        <div className="alert alert-danger">{error}</div>
        <Link to="/" className="btn btn-outline-secondary">← К списку</Link>
      </>
    )
  }

  return (
    <>
      <Link to="/" className="btn btn-outline-secondary btn-sm mb-3">← К списку</Link>
      <h2 className="mb-4">{displayName(valera)}</h2>

      {error && <div className="alert alert-danger">{error}</div>}
      {notice && (
        <div className={`alert alert-${notice.type} alert-dismissible`}>
          {notice.text}
          <button type="button" className="btn-close" onClick={() => setNotice(null)} />
        </div>
      )}

      <div className="row g-4">
        <div className="col-lg-5">
          <div className="card shadow-sm">
            <div className="card-header fw-bold">Состояние</div>
            <div className="card-body">
              <StatBar label="❤️ Здоровье" value={valera.health} variant={healthVariant(valera.health)} />
              <StatBar label="🍷 Алкоголь в крови" value={valera.mana} variant={alcoholVariant(valera.mana)} />
              <StatBar label="😊 Жизнерадостность" value={valera.cheerfulness} min={-10} max={10} variant={moodVariant(valera.cheerfulness)} />
              <StatBar label="🥱 Усталость" value={valera.fatigue} variant={fatigueVariant(valera.fatigue)} />
              <div className="d-flex justify-content-between align-items-center border-top pt-3">
                <span className="fw-semibold">💰 Деньги</span>
                <span className={`fs-4 fw-bold ${valera.money < 0 ? 'text-danger' : 'text-success'}`}>
                  {formatMoney(valera.money)}
                </span>
              </div>
            </div>
          </div>
        </div>

        <div className="col-lg-7">
          <div className="card shadow-sm">
            <div className="card-header fw-bold">Действия</div>
            <div className="card-body">
              <div className="row g-3">
                {ACTIONS.map((a) => {
                  const reason = a.check(valera)
                  return (
                    <div className="col-md-6" key={a.key}>
                      <button
                        className={`btn btn-${a.variant} w-100 text-start`}
                        disabled={busy || !!reason}
                        onClick={() => handleAction(a)}
                      >
                        {a.icon} {a.label}
                      </button>
                      <div className="small text-muted mt-1">{a.effect}</div>
                      {reason && <div className="small text-danger">🚫 {reason}</div>}
                    </div>
                  )
                })}
              </div>
            </div>
          </div>
        </div>
      </div>
    </>
  )
}
