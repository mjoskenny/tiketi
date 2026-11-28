import { useEffect, useRef, useState } from 'react'
import { BrowserQRCodeReader, type IScannerControls } from '@zxing/browser'
import { supabase } from '../lib/supabase'
import type { AgentAssignment } from '../lib/types'
import { CameraIcon, CheckIcon, XIcon } from './Icon'

type Result = 'valid' | 'already_used' | 'invalid' | 'wrong_event' | 'ineligible' | 'error' | null

type Props = {
  assignments: AgentAssignment[]
}

export default function AgentTicketValidator({ assignments }: Props) {
  const validationAssignments = assignments.filter(assignment => assignment.can_validate === true)
  const [eventId, setEventId] = useState(validationAssignments[0]?.event_id ?? '')
  const [ticketCode, setTicketCode] = useState('')
  const [result, setResult] = useState<Result>(null)
  const [ticketName, setTicketName] = useState('')
  const [eventName, setEventName] = useState('')
  const [checkedInAt, setCheckedInAt] = useState('')
  const [error, setError] = useState('')
  const [scanning, setScanning] = useState(false)
  const [cameraOpen, setCameraOpen] = useState(false)
  const [cameraError, setCameraError] = useState('')
  const videoRef = useRef<HTMLVideoElement | null>(null)
  const scannerRef = useRef<IScannerControls | null>(null)
  const scanInProgress = useRef(false)

  useEffect(() => {
    if (!validationAssignments.some(assignment => assignment.event_id === eventId)) {
      setEventId(validationAssignments[0]?.event_id ?? '')
    }
  }, [assignments, eventId, validationAssignments])

  useEffect(() => {
    if (!cameraOpen) return
    let mounted = true
    const reader = new BrowserQRCodeReader()
    void reader.decodeFromConstraints(
      { video: { facingMode: { ideal: 'environment' } }, audio: false },
      videoRef.current!,
      decoded => {
        if (!mounted || !decoded || scanInProgress.current) return
        scanInProgress.current = true
        setCameraOpen(false)
        scannerRef.current?.stop()
        scannerRef.current = null
        void validate(decoded.getText())
      },
    ).then(controls => {
      if (mounted) scannerRef.current = controls
      else controls.stop()
    }).catch(() => {
      setCameraError('Camera access is unavailable. Enter the ticket code manually.')
      setCameraOpen(false)
    })
    return () => {
      mounted = false
      scannerRef.current?.stop()
      scannerRef.current = null
    }
  }, [cameraOpen])

  const validate = async (rawCode = ticketCode) => {
    const code = rawCode.trim()
    if (!code || !eventId || scanning) return
    scanInProgress.current = true
    setScanning(true)
    setResult(null)
    setError('')
    setTicketName('')
    setEventName('')
    setCheckedInAt('')
    const { data, error: validationError } = await supabase.rpc('validate_agent_ticket', {
      p_qr_code: code,
      p_event_id: eventId,
    })
    setScanning(false)
    scanInProgress.current = false
    if (validationError) {
      setError(validationError.message)
      setResult('error')
      return
    }
    const row = Array.isArray(data) ? data[0] : data
    const nextResult = row?.ticket_status as Result | undefined
    if (!nextResult) {
      setError('The ticket could not be validated. Try again.')
      setResult('error')
      return
    }
    setResult(nextResult)
    setTicketName(row.ticket_name ?? '')
    setEventName(row.event_title ?? '')
    setCheckedInAt(row.checked_in_at ?? '')
    setTicketCode('')
  }

  const reset = () => {
    setResult(null)
    setError('')
    setTicketName('')
    setEventName('')
    setCheckedInAt('')
    setTicketCode('')
  }

  if (!validationAssignments.length) {
    return <section className="rounded-2xl border p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <h2 className="text-lg font-bold">Ticket validation</h2>
      <p className="mt-2 text-sm" style={{ color: 'var(--muted-foreground)' }}>No assigned event currently grants ticket validation access.</p>
    </section>
  }

  const selectedEvent = validationAssignments.find(assignment => assignment.event_id === eventId)
  const statusLabel = result === 'valid' ? 'Checked in successfully'
    : result === 'already_used' ? 'Ticket already used'
      : result === 'ineligible' ? 'Ticket is not eligible for entry'
        : result === 'wrong_event' || result === 'invalid' ? 'Ticket not valid for this event'
          : result === 'error' ? 'Validation failed' : ''
  const statusColor = result === 'valid' ? '#22c55e' : result === 'error' ? '#f59e0b' : '#ef4444'

  return <section className="mx-auto w-full max-w-2xl rounded-2xl border p-5 sm:p-7" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
    <div className="flex flex-wrap items-start justify-between gap-3">
      <div><p className="text-[10px] font-bold uppercase tracking-[0.18em]" style={{ color: 'var(--primary)' }}>Event operations</p><h2 className="mt-1 text-2xl font-black" style={{ fontFamily: 'Outfit, sans-serif' }}>Ticket validation</h2><p className="mt-1 text-sm" style={{ color: 'var(--muted-foreground)' }}>Scan the ticket code; access is checked against your active event assignment.</p></div>
      <span className="rounded-full px-3 py-1 text-xs font-bold" style={{ color: 'var(--primary)', background: 'var(--selected)' }}>{selectedEvent?.events?.title ?? 'Assigned event'}</span>
    </div>
    <label className="mt-6 block text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>Assigned event
      <select value={eventId} onChange={event => { setEventId(event.target.value); reset() }} className="mt-2 w-full rounded-xl border px-3 py-3 text-sm" style={{ background: 'var(--muted)', borderColor: 'var(--border)', color: 'var(--foreground)' }}>
        {validationAssignments.map(assignment => <option key={assignment.id} value={assignment.event_id}>{assignment.events?.title ?? 'Assigned event'}</option>)}
      </select>
    </label>
    {result ? <div className="mt-6 rounded-2xl border p-5 text-center" style={{ borderColor: `${statusColor}88`, background: `${statusColor}10` }}>
      <div className="mx-auto flex h-14 w-14 items-center justify-center rounded-full" style={{ color: statusColor, background: `${statusColor}20` }}>{result === 'valid' ? <CheckIcon size={28} /> : <XIcon size={26} />}</div>
      <h3 className="mt-3 text-xl font-black" style={{ color: statusColor }}>{statusLabel}</h3>
      {eventName && <p className="mt-1 text-sm">{eventName}</p>}
      {ticketName && <p className="mt-1 text-sm" style={{ color: 'var(--muted-foreground)' }}>{ticketName}</p>}
      {checkedInAt && <p className="mt-2 text-xs" style={{ color: 'var(--muted-foreground)' }}>{new Date(checkedInAt).toLocaleString()}</p>}
      {error && <p className="mt-2 text-xs text-red-400">{error}</p>}
      <button type="button" onClick={reset} className="mt-5 w-full rounded-xl px-4 py-3 text-sm font-bold" style={{ color: '#000', background: 'var(--primary)' }}>Scan next ticket</button>
    </div> : <>
      <div className="mt-6 overflow-hidden rounded-2xl border" style={{ borderColor: 'var(--border)', background: '#090a0a' }}>
        {cameraOpen ? <video ref={videoRef} muted playsInline className="h-64 w-full object-cover" /> : <div className="flex h-48 flex-col items-center justify-center gap-3 text-center" style={{ color: 'var(--muted-foreground)' }}><CameraIcon size={32} /><p className="text-sm">Scan the attendee&apos;s ticket QR code</p></div>}
      </div>
      <button type="button" disabled={scanning} onClick={() => { setCameraError(''); setCameraOpen(open => !open) }} className="mt-3 w-full rounded-xl border px-4 py-3 text-sm font-bold disabled:opacity-50" style={{ color: 'var(--primary)', borderColor: 'var(--primary)' }}>{cameraOpen ? 'Stop camera' : 'Open QR scanner'}</button>
      {cameraError && <p className="mt-2 text-xs text-red-400">{cameraError}</p>}
      <div className="mt-5 flex gap-2">
        <input value={ticketCode} onChange={event => setTicketCode(event.target.value)} onKeyDown={event => { if (event.key === 'Enter') void validate() }} autoComplete="off" placeholder="Enter ticket code" className="min-w-0 flex-1 rounded-xl border px-3 py-3 font-mono text-sm" style={{ background: 'var(--muted)', borderColor: 'var(--border)', color: 'var(--foreground)' }} />
        <button type="button" disabled={!ticketCode.trim() || scanning} onClick={() => void validate()} className="rounded-xl px-5 py-3 text-sm font-bold disabled:opacity-50" style={{ color: '#000', background: 'var(--primary)' }}>{scanning ? 'Checking…' : 'Validate'}</button>
      </div>
      {error && <p className="mt-3 text-sm text-red-400" role="alert">{error}</p>}
      <p className="mt-4 text-xs" style={{ color: 'var(--muted-foreground)' }}>Attendee contact information and QR contents are never displayed or stored in the validation log.</p>
    </>}
  </section>
}
