import qpassaMarkWhite from '../assets/qpassa-mark-white.png'
import qpassaMarkBlack from '../assets/qpassa-mark-black.png'

export function QPassaMark({ className = '', onError }: { className?: string; onError?: () => void }) {
  const handleImageError = (event: React.SyntheticEvent<HTMLImageElement>) => {
    if (window.getComputedStyle(event.currentTarget).display !== 'none') onError?.()
  }

  return <span className={`qpassa-logo-mark ${className}`} aria-hidden="true">
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-dark" src={qpassaMarkWhite} alt="" onError={handleImageError} />
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-light" src={qpassaMarkBlack} alt="" onError={handleImageError} />
  </span>;
}
