import { useMemo } from 'react';
import qrcode from 'qrcode-generator';

export function TicketQr({ value }: { value: string }) {
  const svg = useMemo(() => {
    const code = qrcode(0, 'M');
    code.addData(value);
    code.make();
    return code.createSvgTag({ cellSize: 4, margin: 16, scalable: true });
  }, [value]);
  return <div className="ticket-qr"><img src={`data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`} width="208" height="208" alt="QPassa ticket QR code" /></div>;
}
