export function QPassaMark({ className = '', onError }: { className?: string; onError?: () => void }) {
  const assetsBase = `${import.meta.env.BASE_URL}assets/`

  return <span className={`qpassa-logo-mark ${className}`} aria-hidden="true">
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-dark" src={`${assetsBase}qpassa-mark-white.png`} alt="" onError={onError} />
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-light" src={`${assetsBase}qpassa-mark-black.png`} alt="" onError={onError} />
  </span>;
}
