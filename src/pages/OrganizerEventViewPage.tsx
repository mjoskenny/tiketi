import { lazy, Suspense, useMemo, useState } from 'react'
import { ArrowLeftIcon, CalendarIcon, ClockIcon, DollarSignIcon, DownloadIcon, EditIcon, MapPinIcon, QrCodeIcon, SearchIcon, TicketIcon, TrendingUpIcon, UsersIcon } from '../components/Icon'
import { formatPrice } from '../data/events'
import type { Event, Order, Ticket } from '../lib/types'
import { supabase } from '../lib/supabase'
import { sendOrderTicketEmails } from '../lib/ticketEmail'
import { currentLocale, formatLocaleDate } from '../lib/locale'
import { RichTextContent } from '../components/RichTextEditor'
import i18n from '../lib/i18n'
import { FEATURES } from '../lib/features'

const CheckInPanel = lazy(() => import('./CheckInPage'))

type Props = {
  event: Event | null
  orders: Order[]
  netRevenueByOrder?: Record<string, number>
  tickets: Ticket[]
  agentOrderMeta: Record<string, { payment_mode: string }>
  canCheckIn: boolean
  canEditEvent: boolean
  canViewSalesData: boolean
  canViewTicketRows: boolean
  canRecordTransaction: boolean
  onTicketsChanged: () => void
  onSaleRecorded: () => void
  loading: boolean
  onBack: () => void
  onEdit: (event: Event) => void
  navigate: (page: string, extra?: unknown) => void
}

function formatDate(value: string) {
  if (!value) return i18n.t('Date to be announced')
  return formatLocaleDate(`${value}T12:00:00`, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
}

function Detail({ Icon, label, value }: { Icon: React.FC<{ size?: number }>; label: string; value: string }) {
  return <div className="organizer-event-view-detail flex min-w-0 items-start gap-3 rounded-xl border p-4" style={{ background: 'rgba(255,255,255,0.025)', borderColor: 'var(--border)' }}>
    <span className="organizer-event-view-detail-icon mt-0.5 text-[var(--primary)]"><Icon size={17} /></span>
    <span className="min-w-0"><small className="block text-[10px] font-bold uppercase tracking-wider" style={{ color: 'var(--muted-foreground)' }}>{label}</small><b className="mt-1 block break-words text-sm">{value}</b></span>
  </div>
}

function TrafficChart({ orders }: { orders: Order[] }) {
  const points = useMemo(() => Array.from({ length: 7 }, (_, index) => {
    const day = new Date()
    day.setHours(0, 0, 0, 0)
    day.setDate(day.getDate() - (6 - index))
    const nextDay = new Date(day)
    nextDay.setDate(day.getDate() + 1)
    return {
      label: day.toLocaleDateString(currentLocale(), { weekday: 'short' }),
      count: orders.filter(order => {
        const created = new Date(order.created_at)
        return created >= day && created < nextDay
      }).length,
    }
  }), [orders])
  const max = Math.max(...points.map(point => point.count), 1)

        return <div className="mt-4 grid h-36 grid-cols-7 items-end gap-2" aria-label={FEATURES.mvpLaunch ? 'Free reservation activity for the past seven days' : i18n.t('Ticket order activity for the past seven days')}>
    {points.map(point => <div key={point.label} className="flex h-full flex-col items-center justify-end gap-2">
      <span className="text-[10px] font-bold" style={{ color: 'var(--muted-foreground)' }}>{point.count}</span>
      <div className="flex w-full flex-1 items-end"><div className="w-full rounded-t-md" style={{ height: `${point.count ? Math.max(10, point.count / max * 100) : 4}%`, background: 'linear-gradient(180deg, var(--primary), rgba(249,112,21,.28))' }} /></div>
      <span className="text-[10px]" style={{ color: 'var(--muted-foreground)' }}>{point.label}</span>
    </div>)}
  </div>
}

function TicketCircle({ capacity, reserved, scanned }: { capacity: number; reserved: number; scanned: number }) {
  const radius = 43
  const circumference = 2 * Math.PI * radius
  const safeCapacity = Math.max(1, capacity)
  const scannedLength = Math.min(scanned / safeCapacity, 1) * circumference
  const reservedLength = Math.min(Math.max(reserved - scanned, 0) / safeCapacity, 1) * circumference
  const reservedPercent = capacity > 0 ? Math.min(100, Math.round(reserved / capacity * 100)) : 0

  return <div className="flex flex-col items-center gap-4 sm:flex-row sm:gap-7">
    <div className="relative h-36 w-36 shrink-0">
            <svg viewBox="0 0 100 100" className="h-full w-full -rotate-90" role="img" aria-label={i18n.t(`${reservedPercent}% of event ticket capacity reserved`)}>
        <circle cx="50" cy="50" r={radius} fill="none" stroke="rgba(255,255,255,.08)" strokeWidth="10" />
        <circle cx="50" cy="50" r={radius} fill="none" stroke="#60a5fa" strokeWidth="10" strokeDasharray={`${scannedLength} ${circumference - scannedLength}`} strokeLinecap="round" />
        <circle cx="50" cy="50" r={radius} fill="none" stroke="var(--primary)" strokeWidth="10" strokeDasharray={`${reservedLength} ${circumference - reservedLength}`} strokeDashoffset={-scannedLength} strokeLinecap="round" />
      </svg>
      <div className="absolute inset-0 flex flex-col items-center justify-center"><strong className="text-2xl font-black">{reservedPercent}%</strong><span className="text-[10px]" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('reserved')}</span></div>
    </div>
    <div className="grid w-full grid-cols-1 gap-3 text-sm">
      {[[i18n.t('Reserved tickets'), reserved, 'var(--primary)'], [i18n.t('Scanned tickets'), scanned, '#60a5fa'], [i18n.t('Available tickets'), Math.max(0, capacity - reserved), 'rgba(255,255,255,.32)']].map(([label, value, color]) => <div key={String(label)} className="flex items-center justify-between gap-4"><span className="flex items-center gap-2 text-xs" style={{ color: 'var(--muted-foreground)' }}><i className="h-2.5 w-2.5 rounded-full" style={{ background: String(color) }} />{String(label)}</span><b>{Number(value).toLocaleString()}</b></div>)}
    </div>
  </div>
}

export default function OrganizerEventViewPage({ event, orders, netRevenueByOrder = {}, tickets, agentOrderMeta, canCheckIn, canEditEvent, canViewSalesData, canViewTicketRows, canRecordTransaction, onTicketsChanged, onSaleRecorded, loading, onBack, onEdit, navigate }: Props) {
  const [checkInOpen, setCheckInOpen] = useState(false)
  const [customerSearch, setCustomerSearch] = useState('')
  const [customerStatus, setCustomerStatus] = useState('all')
  const [selectedTierId, setSelectedTierId] = useState('')
  const [quantity, setQuantity] = useState('1')
  const [paymentMethod, setPaymentMethod] = useState('')
  const [recipientEmail, setRecipientEmail] = useState('')
  const [recipientName, setRecipientName] = useState('')
  const [saleMessage, setSaleMessage] = useState('')
  const [saleError, setSaleError] = useState('')
  const [savingSale, setSavingSale] = useState(false)
  if (!event) {
    return <div className="mx-auto max-w-5xl py-14 text-center">
      <button type="button" onClick={onBack} aria-label={i18n.t('Back to events')} title={i18n.t('Back to events')} className="mb-6 flex h-10 w-10 items-center justify-center rounded-full" style={{ color: 'var(--muted-foreground)' }}><ArrowLeftIcon size={18} /></button>
      <p className="font-bold">{loading ? i18n.t('Loading event…') : i18n.t('Event not found')}</p>
      {!loading && <p className="mt-2 text-sm" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('This event may have been removed or you may not have access to it.')}</p>}
    </div>
  }

  const tiers = event.ticket_tiers ?? []
  const eventTags: string[] = Array.isArray(event.tags)
    ? event.tags.filter((tag: unknown): tag is string => typeof tag === 'string')
    : []
  const eventOrders = orders.filter(order => order.event_id === event.id)
  const confirmedOrders = eventOrders.filter(order => order.status === 'confirmed')
  const netValueForOrder = (order: Order) => netRevenueByOrder[order.id] ?? order.total
  const platformCommission = confirmedOrders.reduce((sum, order) => sum + Math.max(0, Number(order.service_fee) || 0), 0)
  const agentCommission = confirmedOrders.reduce((sum, order) => sum + Math.max(0, netRevenueByOrder[order.id] === undefined ? 0 : (order.total - Math.max(0, Number(order.service_fee) || 0) - netRevenueByOrder[order.id])), 0)
  const eventTickets = tickets.filter(ticket => ticket.event_id === event.id)
  const maxTickets = tiers.length
    ? tiers.reduce((sum, tier) => sum + tier.quantity * Math.max(1, tier.group_size ?? 1), 0)
    : event.capacity
  const ticketsReserved = eventTickets.filter(ticket => ticket.status !== 'cancelled').length
  const checkedIn = eventTickets.filter(ticket => ticket.checked_in_at || ticket.status === 'used').length
  const remaining = Math.max(0, maxTickets - ticketsReserved)
  const salesProgress = maxTickets > 0 ? Math.min(100, Math.round((ticketsReserved / maxTickets) * 100)) : 0
  const netInAppSales = confirmedOrders
    .filter(order => order.payment_method !== 'cash')
    .reduce((sum, order) => sum + netValueForOrder(order), 0)
  const cashSales = confirmedOrders
    .filter(order => order.payment_method === 'cash' || agentOrderMeta[order.id]?.payment_mode === 'cash')
    .reduce((sum, order) => sum + netValueForOrder(order), 0)
  const trafficOrders = eventOrders.filter(order => order.status === 'confirmed')
  const selectedTier = tiers.find(tier => tier.id === selectedTierId) ?? tiers[0]
  const saleQuantity = Number(quantity)
  const saleAmount = selectedTier && Number.isInteger(saleQuantity) && saleQuantity > 0 ? selectedTier.price * saleQuantity : 0
  const customers = (() => {
    const rows = eventOrders.filter(order => order.status === 'confirmed').map(order => {
      const orderTickets = eventTickets.filter(ticket => ticket.order_id === order.id)
      return {
      key: ((order as any).holder_email || (order as any).profiles?.email || order.id).toLowerCase(),
      name: (order as any).holder_name || orderTickets[0]?.holder_name || (order as any).profiles?.full_name || i18n.t('Customer'),
      email: (order as any).holder_email || orderTickets[0]?.holder_email || (order as any).profiles?.email || '',
      phone: (order as any).holder_phone || orderTickets[0]?.holder_phone || '',
      ticketCount: orderTickets.length || order.order_items?.reduce((sum, item) => sum + item.quantity, 0) || 0,
      amount: order.total,
      createdAt: order.created_at,
      status: orderTickets.some(ticket => ticket.status === 'used' || ticket.checked_in_at) ? 'scanned' : 'valid',
    }})
    const grouped = new Map<string, (typeof rows)[number]>()
    rows.forEach(row => {
      const existing = grouped.get(row.key)
      if (existing) {
        existing.ticketCount += row.ticketCount
        existing.amount += row.amount
        if (row.status === 'scanned') existing.status = 'scanned'
        if (row.createdAt < existing.createdAt) existing.createdAt = row.createdAt
      } else grouped.set(row.key, { ...row })
    })
    return [...grouped.values()].sort((a, b) => a.name.localeCompare(b.name))
  })()
  const filteredCustomers = customers.filter(customer => {
    const query = customerSearch.trim().toLowerCase()
    const matchesQuery = !query || `${customer.name} ${customer.email} ${customer.phone}`.toLowerCase().includes(query)
    const matchesStatus = customerStatus === 'all' || customer.status === customerStatus
    return matchesQuery && matchesStatus
  })

  const exportCustomers = () => {
    const csvRows = [
      ...(FEATURES.mvpLaunch
        ? [['Attendee', i18n.t('Email'), i18n.t('Phone'), i18n.t('Tickets'), i18n.t('Status'), i18n.t('Reserved')]]
        : [[i18n.t('Customer'), i18n.t('Email'), i18n.t('Phone'), i18n.t('Tickets'), i18n.t('Amount'), i18n.t('Status'), i18n.t('Purchased')]]),
      ...filteredCustomers.map(customer => FEATURES.mvpLaunch
        ? [customer.name, customer.email, customer.phone, customer.ticketCount, customer.status, new Date(customer.createdAt).toLocaleString()]
        : [customer.name, customer.email, customer.phone, customer.ticketCount, customer.amount, customer.status, new Date(customer.createdAt).toLocaleString()]),
    ]
    const csv = csvRows.map(row => row.map(value => `"${String(value).replace(/"/g, '""')}"`).join(',')).join('\n')
    const link = document.createElement('a')
    link.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8;' }))
    link.download = `${event.title.toLowerCase().replace(/[^a-z0-9]+/g, '-')}-${FEATURES.mvpLaunch ? 'attendees' : 'customers'}.csv`
    link.click()
    URL.revokeObjectURL(link.href)
  }

  const recordTransaction = async () => {
    setSaleError('')
    setSaleMessage('')
    const count = Number(quantity)
    if (!selectedTier) { setSaleError(i18n.t('Choose a ticket type first.')); return }
    if (!Number.isInteger(count) || count < 1) { setSaleError(i18n.t('Enter a valid ticket quantity.')); return }
    if (!paymentMethod) { setSaleError(i18n.t('Select the payment method used.')); return }
    if (!recipientEmail.trim() || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(recipientEmail.trim())) { setSaleError(i18n.t('Enter a valid email address for ticket delivery.')); return }
    setSavingSale(true)
    const { data: orderId, error } = await supabase.rpc('record_organizer_ticket_sale', {
      p_event_id: event.id,
      p_ticket_tier_id: selectedTier.id,
      p_quantity: count,
      p_payment_method: paymentMethod,
      p_holder_name: recipientName.trim() || null,
      p_holder_email: recipientEmail.trim().toLowerCase(),
      p_amount: saleAmount,
    })
    setSavingSale(false)
    if (error || !orderId) { setSaleError(error?.message ?? i18n.t('The transaction could not be recorded.')); return }
    const emailDelivery = await sendOrderTicketEmails(orderId)
    setSaleMessage(emailDelivery.failedCount
      ? i18n.t('Transaction recorded and tickets issued. {{sent}} of {{total}} ticket emails sent. {{reason}}', { sent: emailDelivery.sentCount, total: emailDelivery.total, reason: emailDelivery.reason ?? '' })
      : i18n.t('Transaction recorded. {{count}} ticket(s) emailed successfully.', { count: emailDelivery.sentCount }))
    setRecipientEmail('')
    setRecipientName('')
    setQuantity('1')
    onSaleRecorded()
  }
  const mapQuery = typeof event.venue_latitude === 'number' && typeof event.venue_longitude === 'number'
    ? `${event.venue_latitude},${event.venue_longitude}`
    : `${event.venue}, ${event.city}`
  const mapUrl = `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(mapQuery)}`

  return <>
  <div className="organizer-event-view-page mx-auto w-full max-w-6xl space-y-5 pb-10">
    <div className="organizer-event-view-toolbar">
      <button type="button" onClick={onBack} aria-label={i18n.t('Back to all events')} title={i18n.t('Back to all events')} className="organizer-event-view-icon-button organizer-event-view-action-button" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}><ArrowLeftIcon size={18} /></button>
      <div className="organizer-event-view-actions">
        {canCheckIn && event.status === 'published' && <button type="button" onClick={() => setCheckInOpen(true)} aria-label={i18n.t('Check in guests')} title={i18n.t('Check in guests')} className="organizer-event-view-icon-button organizer-event-view-action-button" style={{ borderColor: 'var(--border)', background: 'rgba(255,255,255,.04)', color: 'var(--foreground)' }}><QrCodeIcon size={17} /></button>}
        {canEditEvent && <button type="button" onClick={() => onEdit(event)} aria-label={i18n.t('Edit event and ticket tiers')} title={i18n.t('Edit event and ticket tiers')} className="organizer-event-view-icon-button organizer-event-view-action-button is-primary" style={{ background: 'var(--primary)', color: '#111' }}><EditIcon size={17} /></button>}
      </div>
    </div>
    <section className="organizer-event-view-hero relative min-h-[260px] overflow-hidden rounded-3xl border" style={{ borderColor: 'var(--border)', background: event.cover_image ? `linear-gradient(90deg, rgba(7,8,8,.94) 0%, rgba(7,8,8,.72) 54%, rgba(7,8,8,.2) 100%), url(${event.cover_image}) center/cover` : 'linear-gradient(130deg, #262018, #121414 70%)' }}>
      <div className="flex min-h-[260px] flex-col justify-end p-6 sm:p-9">
        <div className="mb-4 flex flex-wrap items-center gap-2">
          <span className="rounded-full px-3 py-1 text-[10px] font-black uppercase tracking-wider" style={{ color: event.status === 'published' ? '#86efac' : event.status === 'draft' ? '#ffd27a' : '#fca5a5', background: event.status === 'published' ? 'rgba(34,197,94,.13)' : event.status === 'draft' ? 'rgba(240,165,0,.14)' : 'rgba(239,68,68,.14)' }}>{event.status}</span>
          <span className="rounded-full border px-3 py-1 text-[10px] font-bold uppercase tracking-wider text-white/75" style={{ borderColor: 'rgba(255,255,255,.17)', background: 'rgba(0,0,0,.25)' }}>{event.category}</span>
        </div>
        <h1 className="max-w-3xl text-3xl font-black leading-tight tracking-tight text-white sm:text-5xl">{event.title}</h1>
        <p className="mt-3 flex items-center gap-2 text-sm text-white/75"><MapPinIcon size={15} />{event.venue}{event.city ? ` · ${event.city}` : ''}</p>
      </div>
    </section>

    {!FEATURES.mvpLaunch && canViewSalesData && <section className="organizer-event-view-stats grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-4">
      {[
        { label: i18n.t('Net In-App Sales'), value: formatPrice(netInAppSales), note: i18n.t('After fees, agent commissions, and processed refunds'), Icon: DollarSignIcon, color: 'var(--primary)' },
        { label: i18n.t('Net Cash Sales'), value: formatPrice(cashSales), note: i18n.t('After fees, agent commissions, and processed refunds'), Icon: DollarSignIcon, color: '#86efac' },
        { label: i18n.t('Platform Commissions'), value: formatPrice(platformCommission), note: i18n.t('Deducted from organizer proceeds'), Icon: DollarSignIcon, color: '#c4a7ff' },
        { label: i18n.t('Agent Commissions'), value: formatPrice(agentCommission), note: i18n.t('Earned by ticket agents'), Icon: UsersIcon, color: '#7dd3fc' },
      ].map(({ label, value, note, Icon }) => <article key={label} className="organizer-event-view-stat organizer-overview-stat">
        <span className="organizer-overview-stat-icon"><Icon size={17} /></span>
        <small>{label}</small><strong>{value}</strong><span>{note}</span>
      </article>)}
    </section>}

    <div className="grid gap-5 lg:grid-cols-2">
    {canViewSalesData && <section className="organizer-event-view-panel rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <div className="flex items-start justify-between gap-3"><div><p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{FEATURES.mvpLaunch ? 'Reservations' : i18n.t('Traffic')}</p><h2 className="mt-1 text-lg font-bold">{FEATURES.mvpLaunch ? 'Reservation activity' : i18n.t('Ticket activity')}</h2></div><span className="rounded-lg px-2.5 py-1 text-[10px] font-bold" style={{ background: 'rgba(249,112,21,.1)', color: 'var(--primary)' }}>{i18n.t('Last 7 days')}</span></div>
      <TrafficChart orders={trafficOrders} />
      <p className="mt-3 text-[10px]" style={{ color: 'var(--muted-foreground)' }}>{FEATURES.mvpLaunch ? 'Free reservations per day.' : i18n.t('Orders per day. Public page visit tracking is not currently collected.')}</p>
    </section>}

    {canViewTicketRows && <section className="organizer-event-view-panel rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div><p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{i18n.t('Attendance and inventory')}</p><h2 className="mt-1 text-lg font-bold">{FEATURES.mvpLaunch ? 'Free reservations and check-in' : i18n.t('Tickets summary')}</h2></div>
      </div>
      <div className="mt-4"><TicketCircle capacity={maxTickets} reserved={ticketsReserved} scanned={checkedIn} /></div>
      <div className="mt-5 flex items-center justify-between border-t pt-4 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}><span>{i18n.t('Max tickets')}</span><b style={{ color: 'var(--foreground)' }}>{maxTickets.toLocaleString()}</b></div>
      <p className="mt-4 border-t pt-4 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{eventTickets.length.toLocaleString()} {i18n.t('issued tickets')} · {remaining.toLocaleString()} {i18n.t('remaining')} · {checkedIn.toLocaleString()} {i18n.t('scanned')}</p>
    </section>}
    </div>

    {canViewSalesData && <section className="organizer-event-view-panel organizer-event-view-customers overflow-hidden rounded-2xl border" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <div className="flex flex-col gap-4 border-b p-5 sm:flex-row sm:items-center sm:justify-between" style={{ borderColor: 'var(--border)' }}>
        <div><p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{i18n.t('Audience')}</p><h2 className="mt-1 text-lg font-bold">{FEATURES.mvpLaunch ? 'Attendees' : i18n.t('Event customers')} <span className="text-sm font-medium" style={{ color: 'var(--muted-foreground)' }}>({filteredCustomers.length})</span></h2></div>
        <button type="button" onClick={exportCustomers} disabled={!filteredCustomers.length} className="organizer-orders-export inline-flex items-center justify-center gap-2 rounded-xl px-3.5 py-2.5 text-xs font-bold disabled:cursor-not-allowed disabled:opacity-40"><DownloadIcon size={14} /> {i18n.t('Export CSV')}</button>
      </div>
      <div className="flex flex-col gap-3 p-4 sm:flex-row">
        <label className="organizer-event-audience-search flex min-w-0 flex-1 items-center gap-2 rounded-xl px-3"><SearchIcon size={15} /><input value={customerSearch} onChange={input => setCustomerSearch(input.target.value)} placeholder={FEATURES.mvpLaunch ? 'Search attendee name, email, or phone' : i18n.t('Search name, email, or phone')} className="min-w-0 flex-1 bg-transparent py-2.5 text-xs outline-none" /></label>
        <select value={customerStatus} onChange={input => setCustomerStatus(input.target.value)} aria-label={FEATURES.mvpLaunch ? 'Filter attendees by ticket status' : i18n.t('Filter customers by ticket status')} className="rounded-xl border px-3 py-2.5 text-xs" style={{ background: 'var(--card)', borderColor: 'var(--border)', color: 'var(--foreground)' }}><option value="all">{i18n.t('All ticket status')}</option><option value="valid">{i18n.t('Valid')}</option><option value="scanned">{i18n.t('Scanned')}</option><option value="cancelled">{i18n.t('Cancelled')}</option></select>
      </div>
      <div className="overflow-x-auto">
        <table className="w-full min-w-[760px] text-left text-xs">
          <thead><tr>{(FEATURES.mvpLaunch ? ['Attendee', i18n.t('Email'), i18n.t('Phone'), i18n.t('Tickets'), i18n.t('Status'), i18n.t('Reserved')] : [i18n.t('Customer'), i18n.t('Email'), i18n.t('Phone'), i18n.t('Tickets'), i18n.t('Amount'), i18n.t('Status'), i18n.t('Purchased')]).map(label => <th key={label} className="px-4 py-3 font-semibold">{label}</th>)}</tr></thead>
          <tbody>{filteredCustomers.map(customer => <tr key={customer.key} className="border-t" style={{ borderColor: 'var(--border)' }}><td className="px-4 py-3 font-semibold">{customer.name}</td><td className="px-4 py-3" style={{ color: 'var(--muted-foreground)' }}>{customer.email || '—'}</td><td className="px-4 py-3" style={{ color: 'var(--muted-foreground)' }}>{customer.phone || '—'}</td><td className="px-4 py-3">{customer.ticketCount}</td>{!FEATURES.mvpLaunch && <td className="px-4 py-3 font-bold" style={{ color: 'var(--primary)' }}>{formatPrice(customer.amount)}</td>}<td className="px-4 py-3 capitalize">{customer.status}</td><td className="px-4 py-3" style={{ color: 'var(--muted-foreground)' }}>{new Date(customer.createdAt).toLocaleDateString()}</td></tr>)}
            {filteredCustomers.length === 0 && <tr><td colSpan={FEATURES.mvpLaunch ? 6 : 7} className="px-4 py-12 text-center" style={{ color: 'var(--muted-foreground)' }}>{customers.length ? FEATURES.mvpLaunch ? 'No attendees match these filters.' : i18n.t('No customers match these filters.') : FEATURES.mvpLaunch ? 'No attendees have reserved tickets for this event yet.' : i18n.t('No ticket holders for this event yet.')}</td></tr>}
          </tbody>
        </table>
      </div>
    </section>}

    {canRecordTransaction && !FEATURES.mvpLaunch && <section className="organizer-event-view-panel organizer-event-view-manual-sale rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <div className="mb-5"><p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{i18n.t('Manual sale')}</p><h2 className="mt-1 text-lg font-bold">{i18n.t('Record Transaction')}</h2><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Record a completed payment and issue tickets to the customer.')}</p></div>
      {saleError && <p role="alert" className="mb-4 rounded-xl border px-4 py-3 text-xs" style={{ borderColor: 'rgba(239,68,68,.3)', background: 'rgba(239,68,68,.08)', color: '#fca5a5' }}>{saleError}</p>}
      {saleMessage && <p role="status" className="mb-4 rounded-xl border px-4 py-3 text-xs" style={{ borderColor: 'rgba(34,197,94,.3)', background: 'rgba(34,197,94,.08)', color: '#86efac' }}>{saleMessage}</p>}
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <label className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Ticket')}<select value={selectedTier?.id ?? ''} onChange={input => setSelectedTierId(input.target.value)} className="mt-1.5 w-full rounded-xl border px-3 py-3 text-sm" style={{ background: 'var(--background)', borderColor: 'var(--border)', color: 'var(--foreground)' }}><option value="">{i18n.t('Select ticket')}</option>{tiers.map(tier => <option key={tier.id} value={tier.id}>{tier.name} · {formatPrice(tier.price)}</option>)}</select></label>
        <label className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('How many bought?')}<input type="number" min="1" max={selectedTier ? Math.max(1, selectedTier.quantity - selectedTier.sold) : undefined} value={quantity} onChange={input => setQuantity(input.target.value)} className="mt-1.5 w-full rounded-xl border px-3 py-3 text-sm" style={{ background: 'var(--background)', borderColor: 'var(--border)', color: 'var(--foreground)' }} /></label>
        <label className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Method used')}<select value={paymentMethod} onChange={input => setPaymentMethod(input.target.value)} className="mt-1.5 w-full rounded-xl border px-3 py-3 text-sm" style={{ background: 'var(--background)', borderColor: 'var(--border)', color: 'var(--foreground)' }}><option value="">{i18n.t('Select method')}</option><option value="cash">{i18n.t('Cash')}</option><option value="mobile_money">{i18n.t('Mobile Money')}</option><option value="card">{i18n.t('Card')}</option></select></label>
        <label className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Send ticket to (email)')}<input type="email" value={recipientEmail} onChange={input => setRecipientEmail(input.target.value)} placeholder="customer@example.com" className="mt-1.5 w-full rounded-xl border px-3 py-3 text-sm" style={{ background: 'var(--background)', borderColor: 'var(--border)', color: 'var(--foreground)' }} /></label>
        <label className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Customer name')}<input value={recipientName} onChange={input => setRecipientName(input.target.value)} placeholder={i18n.t('Customer name (optional)')} className="mt-1.5 w-full rounded-xl border px-3 py-3 text-sm" style={{ background: 'var(--background)', borderColor: 'var(--border)', color: 'var(--foreground)' }} /></label>
        <div className="rounded-xl border px-3 py-3" style={{ background: 'var(--background)', borderColor: 'var(--border)' }}><p className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Amount')}</p><p className="mt-1 text-lg font-black" style={{ color: 'var(--primary)' }}>{formatPrice(saleAmount)}</p><p className="mt-0.5 text-[10px]" style={{ color: 'var(--muted-foreground)' }}>{i18n.t('Calculated from ticket price × quantity')}</p></div>
      </div>
      <button type="button" onClick={() => void recordTransaction()} disabled={savingSale || !selectedTier || !paymentMethod || !recipientEmail.trim() || saleAmount <= 0} className="mt-5 rounded-xl px-5 py-3 text-sm font-bold disabled:cursor-not-allowed disabled:opacity-50" style={{ background: 'var(--primary)', color: '#111' }}>{savingSale ? i18n.t('Recording…') : i18n.t('Record transaction & issue ticket')}</button>
    </section>}

    <div className="grid gap-5 lg:grid-cols-[1.15fr_.85fr]">
      <div className="space-y-5">
        <section className="organizer-event-view-panel rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
          <div className="organizer-wallet-panel-heading organizer-event-view-section-heading mb-4"><div><p className="organizer-finance-eyebrow">{i18n.t('Event overview')}</p><h2>{i18n.t('Details')}</h2></div><TrendingUpIcon size={18} /></div>
          <div className="grid gap-3 sm:grid-cols-2">
            <Detail Icon={CalendarIcon} label={i18n.t('Date')} value={event.end_date && event.end_date !== event.date ? `${formatDate(event.date)} – ${formatDate(event.end_date)}` : formatDate(event.date)} />
            <Detail Icon={ClockIcon} label={i18n.t('Time')} value={(() => {
              const start = event.time ? String(event.time).trim() : ''
              const end = event.end_time ? String(event.end_time).trim() : ''
              const formatTime = (value: string) => {
                if (!value || /^0{1,2}:0{1,2}(?::0{1,2})?(?:\+\d{2}:\d{2}|Z)?$/i.test(value) || /^0{1,2}$/i.test(value)) return 'TBA'
                return value.slice(0, 5)
              }
              const startLabel = formatTime(start)
              const endLabel = formatTime(end)
              return startLabel === 'TBA' && endLabel === 'TBA' ? 'TBA' : `${startLabel}${endLabel && endLabel !== 'TBA' ? ` – ${endLabel}` : ''}`
            })()} />
            <Detail Icon={MapPinIcon} label={i18n.t('Venue')} value={`${event.venue}${event.city ? `, ${event.city}` : ''}`} />
            <Detail Icon={UsersIcon} label={i18n.t('Capacity')} value={`${event.capacity.toLocaleString()} ${i18n.t('guests')}`} />
          </div>
          {event.description && <div className="mt-5 border-t pt-5" style={{ borderColor: 'var(--border)' }}><h3 className="text-sm font-bold">{i18n.t('About this event')}</h3><RichTextContent value={event.description} className="mt-2 text-sm leading-6" /></div>}
          {!!eventTags.length && <div className="mt-5 flex flex-wrap gap-2">{eventTags.map(tag => <span key={tag} className="rounded-full border px-3 py-1 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>#{tag}</span>)}</div>}
        </section>

        {canViewTicketRows && <section className="organizer-event-view-panel organizer-event-view-tiers rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
          <div className="organizer-wallet-panel-heading organizer-event-view-section-heading mb-4"><div><p className="organizer-finance-eyebrow">{i18n.t('Inventory')}</p><h2>{i18n.t('Ticket tiers')}</h2></div><span className="organizer-event-view-section-meta">{ticketsReserved.toLocaleString()} {i18n.t('reserved')}</span></div>
          {tiers.length === 0 ? <p className="rounded-xl border p-5 text-sm" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{i18n.t('No ticket tiers have been added.')}</p> : <div className="space-y-3">{tiers.map(tier => {
            const tierRemaining = Math.max(0, tier.quantity - tier.sold)
            const tierPercent = tier.quantity ? Math.min(100, Math.round(tier.sold / tier.quantity * 100)) : 0
            return <div key={tier.id} className="organizer-event-view-tier rounded-xl border p-4" style={{ borderColor: 'var(--border)', background: 'rgba(255,255,255,.02)' }}>
              <div className="flex flex-wrap items-start justify-between gap-3"><div className="min-w-0"><h3 className="text-sm font-bold">{tier.name}</h3><p className="mt-1 text-lg font-black tracking-tight" style={{ color: 'var(--primary)' }}>{tier.price === 0 ? 'Free reservation' : FEATURES.mvpLaunch ? 'Paid checkout unavailable' : formatPrice(tier.price)}</p><p className="mt-0.5 text-[11px]" style={{ color: 'var(--muted-foreground)' }}>{tier.ticket_type === 'consumable' ? i18n.t('Consumable') : i18n.t('Non-consumable')}</p></div><div className="flex items-center gap-2"><span className="rounded-full px-3 py-1 text-[10px] font-bold" style={{ color: 'var(--primary)', background: 'color-mix(in srgb, var(--primary) 12%, transparent)' }}>{tier.sold.toLocaleString()} {FEATURES.mvpLaunch ? 'reserved' : i18n.t('sold')}</span>{canEditEvent && <button type="button" onClick={() => onEdit(event)} aria-label={i18n.t('Edit {{name}} ticket tier', { name: tier.name })} title={i18n.t('Edit {{name}} ticket tier', { name: tier.name })} className="inline-flex items-center gap-1.5 rounded-full px-3 py-2 text-[10px] font-bold transition hover:brightness-110" style={{ background: 'var(--card)', color: 'var(--foreground)' }}><EditIcon size={12} /> {i18n.t('Edit tier')}</button>}</div></div>
              {tier.description && <p className="mt-2 text-xs leading-5" style={{ color: 'var(--muted-foreground)' }}>{tier.description}</p>}
              {(tier.extra_info || (tier.group_size ?? 1) > 1 || tier.expires_at || tier.ticket_type === 'consumable') && <p className="mt-2 text-[11px]" style={{ color: 'var(--muted-foreground)' }}>{[tier.extra_info, tier.consumable_amount ? i18n.t('Includes {{count}} consumable(s)', { count: tier.consumable_amount }) : null, (tier.group_size ?? 1) > 1 ? i18n.t('{{count}} tickets per purchase', { count: tier.group_size ?? 1 }) : null, tier.expires_at ? i18n.t('Expires {{date}}', { date: formatDate(tier.expires_at) }) : null].filter(Boolean).join(' · ')}</p>}
              <div className="mt-3 flex items-center gap-3"><div className="h-1.5 flex-1 overflow-hidden rounded-full" style={{ background: 'rgba(255,255,255,.08)' }}><div className="h-full rounded-full" style={{ width: `${tierPercent}%`, background: 'var(--primary)' }} /></div><span className="shrink-0 text-[10px]" style={{ color: 'var(--muted-foreground)' }}>{tierRemaining.toLocaleString()} {i18n.t('left')} / {tier.quantity.toLocaleString()}</span></div>
            </div>
          })}</div>}
        </section>}
      </div>

      <div className="space-y-5">
        <section className="organizer-event-view-panel rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
          <div className="mb-4"><p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{i18n.t('Location')}</p><h2 className="mt-1 text-lg font-bold">{i18n.t('Venue')}</h2></div>
          <div className="mb-4 flex items-start gap-3"><MapPinIcon size={17} /><div><p className="text-sm font-semibold">{event.venue}</p><p className="text-xs" style={{ color: 'var(--muted-foreground)' }}>{event.city}</p></div></div>
          <div className="overflow-hidden rounded-xl border" style={{ borderColor: 'var(--border)' }}><iframe title={`${event.venue} location map`} src={`https://www.google.com/maps?q=${encodeURIComponent(mapQuery)}&output=embed`} className="h-56 w-full border-0" loading="lazy" referrerPolicy="no-referrer-when-downgrade" /></div>
          <a href={mapUrl} target="_blank" rel="noreferrer" className="organizer-event-map-link mt-3 inline-block text-xs font-bold" style={{ color: 'var(--primary)', background: 'transparent' }}>{i18n.t('Open in Google Maps ↗')}</a>
        </section>

        <section className="organizer-event-view-panel organizer-event-view-policies rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
          <p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{i18n.t('Entry information')}</p><h2 className="mt-1 text-lg font-bold">{i18n.t('Policies')}</h2>
          <div className="mt-4 space-y-3"><div className="rounded-xl p-4" style={{ background: 'rgba(255,255,255,.03)' }}><p className="text-xs font-bold">{i18n.t('Refund policy')}</p><RichTextContent value={event.refund_policy || i18n.t('Tickets are non-refundable')} className="mt-1 text-sm" /></div><div className="rounded-xl p-4" style={{ background: 'rgba(255,255,255,.03)' }}><p className="text-xs font-bold">{i18n.t('Entry policy')}</p><RichTextContent value={event.entry_policy || i18n.t('Valid ID required at entry')} className="mt-1 text-sm" /></div>{event.terms_and_conditions && <div className="rounded-xl p-4" style={{ background: 'rgba(255,255,255,.03)' }}><p className="text-xs font-bold">{i18n.t('Terms & conditions')}</p><RichTextContent value={event.terms_and_conditions} className="mt-1 text-sm" /></div>}</div>
        </section>

        {canViewTicketRows && <section className="organizer-event-view-panel rounded-2xl border p-5 sm:p-6" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
          <div className="flex items-center justify-between gap-3"><div><p className="text-[10px] font-black uppercase tracking-[.2em]" style={{ color: 'var(--primary)' }}>{FEATURES.mvpLaunch ? 'Reservation progress' : i18n.t('Sales progress')}</p><h2 className="mt-1 text-lg font-bold">{i18n.t('Capacity')}</h2></div><span className="text-sm font-black">{salesProgress}%</span></div>
          <div className="mt-4 h-2.5 overflow-hidden rounded-full" style={{ background: 'rgba(255,255,255,.08)' }}><div className="h-full rounded-full" style={{ width: `${salesProgress}%`, background: 'linear-gradient(90deg, var(--primary), #ffc176)' }} /></div>
          <div className="mt-2 flex justify-between text-xs" style={{ color: 'var(--muted-foreground)' }}><span>{ticketsReserved.toLocaleString()} {i18n.t('reserved')}</span><span>{maxTickets.toLocaleString()} {i18n.t('total tickets')}</span></div>
          <p className="mt-4 border-t pt-4 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{eventOrders.length.toLocaleString()} {i18n.t('total orders')} · {checkedIn.toLocaleString()} {i18n.t('checked in')}</p>
        </section>}
      </div>
    </div>
  </div>
  {checkInOpen && <Suspense fallback={null}><CheckInPanel eventId={event.id} eventTitle={event.title} canViewTicketRows={canViewTicketRows} onTicketsChanged={onTicketsChanged} onClose={() => setCheckInOpen(false)} /></Suspense>}
  </>
}
