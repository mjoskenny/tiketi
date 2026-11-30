import type { SyntheticEvent } from 'react'
import blackMark from '../assets/qpassa-mark-black.png'
import whiteMark from '../assets/qpassa-mark-white.png'

export function QPassaMark({ className = '', onError }: { className?: string; onError?: () => void }) {
  const handleImageError = (event: SyntheticEvent<HTMLImageElement>) => {
    const view = event.currentTarget.ownerDocument.defaultView
    if (view && view.getComputedStyle(event.currentTarget).display !== 'none') onError?.()
  }

  return <span className={`qpassa-logo-mark ${className}`} aria-hidden="true">
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-dark" src={whiteMark} alt="" onError={handleImageError} />
    <img className="qpassa-logo-mark-image qpassa-logo-mark-on-light" src={blackMark} alt="" onError={handleImageError} />
  </span>;
}
