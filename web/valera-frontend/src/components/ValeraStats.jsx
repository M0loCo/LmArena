import { useCallback, useEffect, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { doAction, getById } from '../api'
import { ACTIONS } from '../actions'
import StatBar from './StatBar'

export default function ValeraStats() {
  const { id } = useParams()
  const navigate = useNavigate()
  const [valera, setValera] = useState(null)
  const [loading, setLoading] = useState(true)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [forbidden, setForbidden] = useState(false)

  const load = useCallback(async () => {
    try {
      setValera(await getById(id))
      setForbidden(false)
      setError('')
    } catch (e) {
      if (e.status === 401) {
        navigate('/login')
        return
      }
      if (e.status === 403) {
        setForbidden(true)
        setValera(null)
      } else {
        setError(e.message)
      }
    } finally {
      setLoading(false)
    }
  }, [id, navigate])

  useEffect(() => {
    load()
  }, [load])

  async function handleAction(action) {
    setBusy(true)
    try {
      await doAction(id, action.key)
    } catch (e) {
      if (e.status === 401) {
        navigate('/login')
        return
      }
      setError(e.message)
    } finally {
      await load()
      setBusy(false)
    }
  }

  if (loading) return <div className="text-center py-5"><div className="spinner-border" /></div>

  if (forbidden) {
    return (
      <>
        <div className="alert alert-warning">Нет доступа к этой Валере</div>
        <Link to="/" className="btn btn-outline-secondary">К списку</Link>
      </>
    )
  }

  if (!valera) {
    return (
      <>
        <div className="alert alert-danger">{error}</div>
        <Link to="/" className="btn btn-outline-secondary">К списку</Link>
      </>
    )
  }

  return (
    <>
      <Link to="/" className="btn btn-outline-secondary btn-sm mb-3">К списку</Link>
      <h2 className="mb-4">{valera.name || 'Без имени'}</h2>

      {error && <div className="alert alert-danger">{error}</div>}

      <div className="row g-4">
        <div className="col-lg-5">
          <div className="card shadow-sm">
            <div className="card-header fw-bold">Состояние</div>
            <div className="card-body">
              <StatBar label="Здоровье" value={valera.health} />
              <StatBar label="Алкоголь" value={valera.mana} />
              <StatBar label="Жизнерадостность" value={valera.cheerfulness} min={-10} max={10} />
              <StatBar label="Усталость" value={valera.fatigue} />
              <div className="d-flex justify-content-between border-top pt-3">
                <span className="fw-semibold">Деньги</span>
                <span className="fw-bold">{valera.money} $</span>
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
                  const reason = a.check?.(valera)
                  return (
                    <div className="col-md-6" key={a.key}>
                      <button
                        className="btn btn-primary w-100"
                        disabled={busy || !!reason}
                        onClick={() => handleAction(a)}
                      >
                        {a.label}
                      </button>
                      {reason && <div className="small text-danger mt-1">{reason}</div>}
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
