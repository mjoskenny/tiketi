export function QPassaMark({ className = '', onError }: { className?: string; onError?: () => void }) {
  return <span className={`qpassa-logo-mark ${className}`} aria-hidden="true">
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-dark" src="/assets/qpassa-mark-white.png" alt="" onError={onError} />
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-light" src="/assets/qpassa-mark-black.png" alt="" onError={onError} />
  </span>;
}
