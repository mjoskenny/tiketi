import { useState } from 'react';
import { QPassaMark } from '../../../src/components/QPassaMark';

export function Brand() {
  const [failed, setFailed] = useState(false);
  return <span className="qpassa-brand">{failed ? <span className="qpassa-logo-fallback" aria-hidden="true">QPassa</span> : <QPassaMark className="qpassa-brand-symbol" onError={() => setFailed(true)} />}<strong>QPassa</strong></span>;
}
