export default function StatBar({ label, value, min = 0, max = 100 }) {
  const percent = Math.max(0, Math.min(100, Math.round(((value - min) / (max - min)) * 100)))

  return (
    <div className="mb-3">
      <div className="d-flex justify-content-between small mb-1">
        <span className="fw-semibold">{label}</span>
        <span>{value}</span>
      </div>
      <div className="progress" style={{ height: '1.25rem' }}>
        <div className="progress-bar" style={{ width: `${percent}%` }} />
      </div>
    </div>
  )
}
