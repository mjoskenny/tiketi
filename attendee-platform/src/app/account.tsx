import { useEffect, useMemo, useState, type ReactNode } from 'react';
import { NavLink, useNavigate, useParams } from 'react-router';
import { useAttendeeData, type AttendeeOrder } from './data';
import { useAuth } from '../../../src/context/AuthContext';
import { requestSignIn } from './auth-request';
import { EventCard } from './pages';
import { AccountNavigation, AppIcon } from './navigation';
import { Brand } from './brand';
import { TicketQr } from './ticket-code';
import qrcode from 'qrcode-generator';
import { supabase } from '../../../src/lib/supabase';
import { getEventStartTimestamp, hasEventEnded } from '../../../src/lib/eventTime';
import { eventPath, organizerPath } from '../../../src/lib/share';

const panel = 'account-panel rounded-[26px] border border-white/10 bg-[#1d1d1d] p-5 sm:p-7';
const muted = 'text-sm leading-relaxed text-[#bdbdbd]';
const money = (value: number) => new Intl.NumberFormat('fr-BI', { style: 'currency', currency: 'BIF', maximumFractionDigits: 0 }).format(value);
const isCancelled = (order: AttendeeOrder) => ['cancelled', 'refunded'].includes(order.status);
const sortByUpcomingEvent = <T extends { eventStartDate?: string | null; time?: string | null; endTime?: string | null; endDate?: string | null; created_at?: string }>(items: T[]) => [...items].sort((a, b) => {
  const aStart = a.eventStartDate ? getEventStartTimestamp(a.eventStartDate, a.time) : Number.NaN;
  const bStart = b.eventStartDate ? getEventStartTimestamp(b.eventStartDate, b.time) : Number.NaN;
  const aHasDate = Number.isFinite(aStart);
  const bHasDate = Number.isFinite(bStart);
  const aUpcoming = aHasDate && !hasEventEnded(a.eventStartDate!, a.time, a.endTime, Date.now(), a.endDate);
  const bUpcoming = bHasDate && !hasEventEnded(b.eventStartDate!, b.time, b.endTime, Date.now(), b.endDate);
  if (aUpcoming !== bUpcoming) return aUpcoming ? -1 : 1;
  if (aHasDate && bHasDate && aStart !== bStart) return aUpcoming ? aStart - bStart : bStart - aStart;
  return (b.created_at ?? '').localeCompare(a.created_at ?? '');
});
const displayTicketStatus = (order: AttendeeOrder, ticket: AttendeeOrder['tickets'][number]) =>
  ticket.status === 'valid' && order.eventStartDate && hasEventEnded(order.eventStartDate, order.time, order.endTime, Date.now(), order.endDate)
    ? 'expired'
    : ticket.status;

async function downloadTicketPdf(order: AttendeeOrder, ticket: AttendeeOrder['tickets'][number]) {
  const { jsPDF } = await import('jspdf');
  const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: [100, 170] });
  const pageWidth = 100;
  const pageHeight = 170;
  const ticketType = ticket.tier || 'Admission';
  const ticketHolder = ticket.holder_name || 'Attendee';
  const shortReference = (ticket.id || ticket.qr_code).slice(0, 12).toUpperCase() || '—';

  const toJpegDataUrl = async (url: string) => {
    try {
      const response = await fetch(url);
      if (!response.ok) return null;
      const imageBlob = await response.blob();
      const imageUrl = URL.createObjectURL(imageBlob);
      try {
        const image = new Image();
        image.src = imageUrl;
        await image.decode();
        const canvas = document.createElement('canvas');
        canvas.width = image.naturalWidth;
        canvas.height = image.naturalHeight;
        const context = canvas.getContext('2d');
        if (!context) return null;
        context.drawImage(image, 0, 0);
        return canvas.toDataURL('image/jpeg', 0.88);
      } finally {
        URL.revokeObjectURL(imageUrl);
      }
    } catch {
      return null;
    }
  };

  const qrDataUrl = async () => {
    try {
      const qr = qrcode(0, 'M');
      qr.addData(ticket.qr_code);
      qr.make();
      const svg = qr.createSvgTag({ cellSize: 8, margin: 4, scalable: true });
      const svgUrl = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml;charset=utf-8' }));
      try {
        const image = new Image();
        image.src = svgUrl;
        await image.decode();
        const canvas = document.createElement('canvas');
        canvas.width = 800;
        canvas.height = 800;
        const context = canvas.getContext('2d');
        if (!context) return null;
        context.fillStyle = '#ffffff';
        context.fillRect(0, 0, canvas.width, canvas.height);
        context.drawImage(image, 0, 0, canvas.width, canvas.height);
        return canvas.toDataURL('image/png');
      } finally {
        URL.revokeObjectURL(svgUrl);
      }
    } catch {
      return null;
    }
  };

  const [cover, qr] = await Promise.all([
    order.image ? toJpegDataUrl(order.image) : Promise.resolve(null),
    qrDataUrl(),
  ]);

  pdf.setFillColor(241, 240, 235);
  pdf.rect(0, 0, pageWidth, pageHeight, 'F');
  pdf.setFillColor(41, 41, 41);
  pdf.rect(0, 0, pageWidth, 52, 'F');
  if (cover) {
    pdf.addImage(cover, 'JPEG', 0, 0, pageWidth, 52);
    pdf.setFillColor(0, 0, 0);
    pdf.setGState(new (pdf.GState as any)({ opacity: 0.38 }));
    pdf.rect(0, 0, pageWidth, 52, 'F');
    pdf.setGState(new (pdf.GState as any)({ opacity: 1 }));
  }

  pdf.setFillColor(249, 112, 21);
  pdf.circle(11, 12, 3.2, 'F');
  pdf.setTextColor(255, 255, 255);
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(7);
  pdf.text('Q', 11, 13.2, { align: 'center' });
  pdf.setFontSize(9);
  pdf.text('QPassa', 16, 13);
  pdf.setFontSize(15);
  const titleLines = pdf.splitTextToSize(order.title || 'Event', 82).slice(0, 2);
  pdf.text(titleLines, 8, titleLines.length > 1 ? 37 : 42);
  pdf.setFont('helvetica', 'normal');
  pdf.setFontSize(6.5);
  pdf.text(pdf.splitTextToSize(order.location || 'Venue to be announced', 82).slice(0, 1), 8, 48);

  pdf.setFillColor(241, 240, 235);
  pdf.rect(0, 52, pageWidth, 49, 'F');
  pdf.setTextColor(25, 25, 25);
  pdf.setDrawColor(170, 170, 170);
  pdf.setLineWidth(0.25);
  pdf.setFontSize(7);
  const tierWidth = Math.min(72, Math.max(18, pdf.getTextWidth(ticketType) + 8));
  pdf.roundedRect(8, 57, tierWidth, 7, 3.5, 3.5, 'S');
  pdf.setFont('helvetica', 'normal');
  pdf.setFontSize(6.5);
  pdf.text(ticketType, 12, 61.6, { maxWidth: tierWidth - 8 });
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(8);
  pdf.text(order.date || 'Date to be announced', 8, 73);
  pdf.setFont('helvetica', 'normal');
  pdf.setTextColor(85, 85, 85);
  pdf.setFontSize(6.5);
  pdf.text(`${order.time || 'Time to be announced'} · Local event time`, 8, 78);
  pdf.setDrawColor(207, 206, 200);
  pdf.line(8, 83, pageWidth - 8, 83);
  pdf.setTextColor(85, 85, 85);
  pdf.setFontSize(5.5);
  pdf.text('ISSUED TO', 8, 89);
  pdf.text('TICKET REFERENCE', 65, 89);
  pdf.setTextColor(25, 25, 25);
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(6.5);
  pdf.text(pdf.splitTextToSize(ticketHolder, 52).slice(0, 2), 8, 94);
  pdf.text(shortReference, 65, 94, { maxWidth: 27 });

  pdf.setFillColor(241, 240, 235);
  pdf.circle(2, 101, 3, 'F');
  pdf.circle(pageWidth - 2, 101, 3, 'F');
  pdf.setDrawColor(170, 169, 169);
  pdf.setLineDashPattern([1, 1], 0);
  pdf.line(9, 101, pageWidth - 9, 101);
  pdf.setLineDashPattern([], 0);
  pdf.setTextColor(25, 25, 25);
  pdf.setFont('helvetica', 'bold');
  pdf.setFontSize(6.5);
  pdf.text('QPASSA TICKET', 8, 109);
  pdf.setDrawColor(65, 65, 65);
  pdf.roundedRect(88, 106, 4, 3, 0.6, 0.6, 'S');
  pdf.line(90, 106, 90, 109);
  pdf.setFillColor(241, 240, 235);
  pdf.circle(90, 107.5, 0.55, 'F');
  pdf.setFillColor(255, 255, 255);
  pdf.setDrawColor(220, 216, 207);
  pdf.roundedRect(32, 114, 36, 36, 2.5, 2.5, 'FD');
  if (qr) pdf.addImage(qr, 'PNG', 35, 117, 30, 30);
  pdf.setFont('courier', 'normal');
  pdf.setFontSize(4.5);
  pdf.text(ticket.id || ticket.qr_code, pageWidth / 2, 155, { align: 'center', maxWidth: 86 });
  pdf.setFont('helvetica', 'normal');
  pdf.setTextColor(85, 85, 85);
  pdf.setFontSize(5);
  pdf.text('Present this QR code at the event entrance.', pageWidth / 2, 160, { align: 'center' });

  pdf.save(`qpassa-ticket-${ticket.id.slice(0, 8)}.pdf`);
}

function AccountPage({ title, description, children, back = '/profile' }: { title: string; description: string; children: ReactNode; back?: string }) {
  const backLabel = back === '/orders' ? 'Orders' : back === '/tickets' ? 'My tickets' : back === '/help' ? 'Help' : back === '/organizers' ? 'Organizers' : back === '/' ? 'Discover' : 'Profile';
  return <main className="profile-page"><header className="list-header page-list-header gap-3">
    <NavLink className="icon-button shrink-0" to={back} aria-label={`Back to ${backLabel}`}><span aria-hidden="true">‹</span></NavLink>
    <h1 className="text-center">{title}</h1><NavLink className="icon-button shrink-0" to="/help" aria-label="Help and support">?</NavLink>
  </header><p className="page-header-copy break-words">{description}</p><AccountNavigation /><div className="mt-8">{children}</div></main>;
}

function Empty({ title, children }: { title: string; children: ReactNode }) {
  return <div className={`${panel} grid min-h-64 justify-items-start content-center gap-4`}><h2 className="text-2xl font-bold">{title}</h2><p className={muted}>{children}</p><NavLink to="/events" className="white-action">Explore events →</NavLink></div>;
}

function OrderImage({ order }: { order: AttendeeOrder }) {
  return <div className="h-44 overflow-hidden rounded-2xl bg-[#303030]" role="img" aria-label={order.title}>{order.image && <img className="h-full w-full object-cover" alt="" src={order.image} />}</div>;
}

function SignInNotice() {
  return <div className={panel}><h2 className="text-2xl font-bold">Sign in to continue</h2><p className={`${muted} mt-3`}>Use your QPassa account to see your profile, orders, and tickets.</p><button type="button" className="white-action mt-5" onClick={() => requestSignIn()}>Sign in</button></div>;
}

function OrderStatus({ status }: { status: string }) {
  return <span className="inline-flex w-fit rounded-full bg-white/10 px-3 py-2 text-xs font-bold uppercase tracking-wider">{status}</span>;
}

export function OrdersPage() {
  const { user } = useAuth();
  const { orders, orderLoading } = useAttendeeData();
  const [filter, setFilter] = useState('All');
  const [search, setSearch] = useState('');
  const filtered = useMemo(() => sortByUpcomingEvent(orders.filter(order => (filter === 'All' || (filter === 'Cancelled' ? isCancelled(order) : !isCancelled(order))) && `${order.title} ${order.id}`.toLowerCase().includes(search.toLowerCase()))), [orders, filter, search]);
  if (!user) return <AccountPage title="Orders" description="Your QPassa orders."><SignInNotice /></AccountPage>;
  return <AccountPage title="Orders" description="Your orders and their current status.">
    <div className="mb-6 flex flex-wrap items-center justify-between gap-4"><label className="search-box !m-0 w-full sm:max-w-sm"><span className="sr-only">Search orders</span><input className="!text-sm" placeholder="Search event or order reference..." value={search} onChange={e => setSearch(e.target.value)} /></label><div className="flex gap-2">{['All', 'Active', 'Cancelled'].map(value => <button key={value} className={filter === value ? 'white-action' : 'secondary-action'} aria-pressed={filter === value} onClick={() => setFilter(value)}>{value}</button>)}</div></div>
    {orderLoading ? <p role="status" className={muted}>Loading your orders…</p> : filtered.length ? <div className="grid gap-5 md:grid-cols-2 xl:grid-cols-3">{filtered.map(order => <article className={panel} key={order.id}><OrderImage order={order} /><div className="mt-5"><OrderStatus status={order.status} /><h2 className="mt-3 text-2xl font-bold">{order.title}</h2><p className={`${muted} mt-2`}>{order.date} · {order.time}</p><p className={`${muted} mt-1`}>{order.quantity} tickets</p><div className="mt-5 flex items-center justify-between gap-3"><strong>{money(order.total)}</strong><NavLink className="white-action" to={`/orders/${order.id}`}>Order details →</NavLink></div></div></article>)}</div> : <Empty title={orders.length ? 'No matching orders' : 'No orders yet.'}>{orders.length ? 'Try another search or status.' : 'Orders associated with your QPassa account will appear here.'}</Empty>}
  </AccountPage>;
}

export function OrderDetailPage() {
  const { orderId } = useParams();
  const { user } = useAuth();
  const attendeeData = useAttendeeData();
  const { orders, orderLoading, refreshOrders } = attendeeData;
  const [cancellationMessage, setCancellationMessage] = useState('');
  const order = orders.find(item => item.id === orderId);
  const cancelReservation = async () => {
    if (!order || !window.confirm('Cancel this free ticket reservation? This cannot be undone.')) return;
    setCancellationMessage('Cancelling reservation…');
    const { error } = await supabase.rpc('cancel_my_free_ticket_order', { p_order_id: order.id });
    if (error) { setCancellationMessage(error.message); return; }
    await refreshOrders();
    setCancellationMessage('Your free reservation has been cancelled.');
  };
  if (!user) return <AccountPage title="Order details" description="Your QPassa order."><SignInNotice /></AccountPage>;
  if (orderLoading) return <AccountPage title="Order details" description="Loading your order."><p role="status" className={muted}>Loading order…</p></AccountPage>;
  if (!order) return <AccountPage title="Order not found" description="This order is not available to your account." back="/orders"><Empty title="We couldn’t find that order.">Check your order list or contact QPassa support.</Empty></AccountPage>;
  return <AccountPage title="Order details" description={`Reference · ${order.id}`} back="/orders"><div className="grid items-start gap-6 lg:grid-cols-[1.15fr_.85fr]">
    <section className={panel}><OrderImage order={order} /><div className="mt-5"><OrderStatus status={order.status} /><h2 className="mt-4 text-3xl font-bold">{order.title}</h2><p className={`${muted} mt-3`}>{order.date} · {order.time}</p><p className={`${muted} mt-1`}>{order.location}</p>{order.event_id && <NavLink className="secondary-action mt-5 w-fit" to={eventPath(attendeeData.events.find(event => event.id === order.event_id) ?? { id: order.event_id, title: order.title }, attendeeData.events)}>View event →</NavLink>}</div>
              <h3 className="mt-8 text-xl font-bold">Tickets in this order</h3>{order.tickets.length ? <div className="mt-4 space-y-3">{order.tickets.map((ticket, index) => <NavLink className="flex min-h-16 items-center justify-between gap-3 rounded-2xl bg-[#303030] p-4 text-sm" key={ticket.id} to={`/tickets/${order.id}/${index + 1}`}><span><strong className="block">{ticket.tier || `Ticket ${index + 1}`}</strong><span className="mt-1 block text-[#bdbdbd]">{ticket.holder_name || 'Attendee'}</span></span><OrderStatus status={displayTicketStatus(order, ticket)} /></NavLink>)}</div> : <p className={`${muted} mt-3`}>No issued tickets are attached to this order.</p>}
    </section><aside className={`${panel} space-y-5`}><h2 className="text-2xl font-bold">Order summary</h2><p className={muted}>Placed {new Date(order.created_at).toLocaleString()}</p><dl className="space-y-4 text-sm"><div className="flex justify-between"><dt>Subtotal</dt><dd>{money(order.subtotal)}</dd></div><div className="flex justify-between"><dt>Service fee</dt><dd>{money(order.service_fee)}</dd></div><div className="flex justify-between border-t border-white/15 pt-4 text-xl font-bold"><dt>Total</dt><dd>{money(order.total)}</dd></div></dl>{order.status === 'confirmed' && order.total === 0 && <button type="button" className="secondary-action w-full" onClick={() => void cancelReservation()}>Cancel free reservation</button>}{cancellationMessage && <p role="status" className={muted}>{cancellationMessage}</p>}<p className={muted}>For event changes or questions about this order, contact the event organiser. Free reservation cancellation is available before the event starts.</p><NavLink className="secondary-action" to="/help">Help & support</NavLink></aside>
  </div></AccountPage>;
}

type AttendeeNotification = { id: string; type: string; title: string; body: string; event_id: string | null; read_at: string | null; created_at: string };

export function NotificationsPage() {
  const { user } = useAuth();
  const attendeeData = useAttendeeData();
  const [rows, setRows] = useState<AttendeeNotification[]>([]);
  const [loading, setLoading] = useState(true);
  const [message, setMessage] = useState('');
  const load = async () => {
    if (!user) { setRows([]); setLoading(false); return; }
    setLoading(true);
    const { data, error } = await supabase.from('notifications')
      .select('id, type, title, body, event_id, read_at, created_at')
      .eq('user_id', user.id).is('organizer_id', null)
      .order('created_at', { ascending: false }).limit(100);
    if (error) setMessage('Notifications could not be loaded. Please try again.');
    setRows((data ?? []) as AttendeeNotification[]);
    setLoading(false);
  };
  useEffect(() => { void load(); }, [user?.id]);
  const markRead = async (row: AttendeeNotification) => {
    if (row.read_at || !user) return;
    const readAt = new Date().toISOString();
    const { error } = await supabase.from('notifications').update({ read_at: readAt }).eq('id', row.id).eq('user_id', user.id);
    if (error) { setMessage('This notification could not be updated.'); return; }
    setRows(current => current.map(item => item.id === row.id ? { ...item, read_at: readAt } : item));
  };
  const markAllRead = async () => {
    if (!user) return;
    const readAt = new Date().toISOString();
    const { error } = await supabase.from('notifications').update({ read_at: readAt }).eq('user_id', user.id).is('organizer_id', null).is('read_at', null);
    if (error) { setMessage('Notifications could not be updated.'); return; }
    setRows(current => current.map(item => item.read_at ? item : { ...item, read_at: readAt }));
  };
  if (!user) return <AccountPage title="Notifications" description="Updates about your QPassa activity."><SignInNotice /></AccountPage>;
  return <AccountPage title="Notifications" description="Updates about your saved events and tickets.">
    <div className="mb-5 flex items-center justify-between gap-3"><p className={muted}>{rows.filter(row => !row.read_at).length} unread</p><button type="button" className="secondary-action" disabled={!rows.some(row => !row.read_at)} onClick={() => void markAllRead()}>Mark all read</button></div>
    {message && <p role="status" className={`${muted} mb-4`}>{message}</p>}
    {loading ? <p role="status" className={muted}>Loading notifications…</p> : rows.length ? <div className="space-y-3">{rows.map(row => { const event = attendeeData.events.find(item => item.id === row.event_id); return <article key={row.id} className={`${panel} ${row.read_at ? 'opacity-75' : ''}`}><div className="flex items-start justify-between gap-4"><div><p className="text-xs font-bold uppercase tracking-wider text-[#f2a65a]">{row.type}</p><h2 className="mt-2 text-lg font-bold">{row.title}</h2><p className={`${muted} mt-2`}>{row.body}</p><p className={`${muted} mt-3`}>{new Date(row.created_at).toLocaleString()}</p><div className="mt-4 flex gap-3">{row.event_id && <NavLink className="secondary-action" to={eventPath(event ?? { id: row.event_id, title: row.title }, attendeeData.events)} onClick={() => void markRead(row)}>View event</NavLink>}{!row.read_at && <button type="button" className="secondary-action" onClick={() => void markRead(row)}>Mark read</button>}</div></div>{!row.read_at && <span aria-label="Unread" className="mt-1 size-2 shrink-0 rounded-full bg-[#f2a65a]" />}</div></article>;})}</div> : <Empty title="No notifications yet">Updates about your QPassa events and tickets will appear here.</Empty>}
  </AccountPage>;
}

export function TicketsPage() {
  const { user } = useAuth();
  const { orders, orderLoading } = useAttendeeData();
  const [filter, setFilter] = useState('Active');
  const tickets = sortByUpcomingEvent(orders).flatMap(order => order.tickets.map((ticket, index) => ({ order, ticket, index, status: displayTicketStatus(order, ticket) }))).filter(({ status }) => filter === 'All' || (filter === 'Used / cancelled' ? ['cancelled', 'used'].includes(status) : filter === 'Expired' ? status === 'expired' : status === 'valid'));
  if (!user) return <AccountPage title="My tickets" description="Your issued QPassa tickets."><SignInNotice /></AccountPage>;
  return <AccountPage title="My tickets" description="Your tickets and their current entry status.">
    <div className="mb-6 flex flex-wrap gap-2">{['Active', 'Expired', 'Used / cancelled', 'All'].map(value => <button className={filter === value ? 'white-action' : 'secondary-action'} key={value} aria-pressed={filter === value} onClick={() => setFilter(value)}>{value}</button>)}</div>
    {orderLoading ? <p role="status" className={muted}>Loading your tickets…</p> : tickets.length ? <div className="grid gap-5 md:grid-cols-2 xl:grid-cols-3">{tickets.map(({ order, ticket, index, status }) => <article key={ticket.id} className={panel}><OrderImage order={order} /><div className="mt-5"><OrderStatus status={status} /><h2 className="mt-3 text-2xl font-bold">{order.title}</h2><p className={`${muted} mt-2`}>{order.date} · {order.time}</p><p className={`${muted} mt-2`}>{ticket.tier || 'Ticket'} · {ticket.holder_name || 'Attendee'}</p><NavLink className="white-action mt-5" to={`/tickets/${order.id}/${index + 1}`}>View ticket →</NavLink></div></article>)}</div> : <Empty title="No tickets to show.">Tickets issued for your orders will appear here.</Empty>}
  </AccountPage>;
}

export function TicketPage() {
  const { orderId, ticketNumber } = useParams();
  const { user } = useAuth();
  const { orders, orderLoading } = useAttendeeData();
  const order = orders.find(item => item.id === orderId);
  const number = Number(ticketNumber);
  const ticket = order?.tickets[number - 1];
  if (!user) return <AccountPage title="Your ticket" description="Your QPassa ticket."><SignInNotice /></AccountPage>;
  if (orderLoading) return <AccountPage title="Your ticket" description="Loading your ticket."><p role="status" className={muted}>Loading ticket…</p></AccountPage>;
  if (!order || !ticket) return <AccountPage title="Ticket not found" description="This ticket is not available to your account." back="/tickets"><Empty title="Looking for your ticket?">Open My Tickets to see the tickets attached to your orders.</Empty></AccountPage>;
  const ticketStatus = displayTicketStatus(order, ticket);
  return <AccountPage title="Your ticket" description="Your QPassa admission ticket." back="/tickets"><div className="mx-auto grid max-w-5xl items-start gap-8 md:grid-cols-[1.15fr_.85fr]">
    <article className={`admission-ticket ${ticketStatus !== 'valid' ? 'cancelled' : ''}`} aria-label={`Ticket for ${order.title}`}><div className="ticket-artwork">{order.image && <img alt="" src={order.image} />}<div className="ticket-artwork-shade" /><div className="ticket-brandline"><Brand /><span className="ticket-status-tag">{ticketStatus.toUpperCase()}</span></div><div className="ticket-event-title"><h2>{order.title}</h2><span><AppIcon name="location" size={16} />{order.location}</span></div></div>
      <div className="ticket-main-info"><div className="ticket-admission-row"><span className="ticket-tier">{ticket.tier || 'Admission'}</span><span>{ticketStatus.toUpperCase()}</span></div><div className="ticket-date-row"><AppIcon name="calendar" size={23} /><div><strong>{order.date}</strong><span>{order.time} · Local event time</span></div></div><dl className="ticket-attendee-grid"><div><dt>ISSUED TO</dt><dd>{ticket.holder_name || 'Attendee'}</dd></div><div><dt>TICKET REFERENCE</dt><dd>{ticket.id.slice(0, 12).toUpperCase()}</dd></div></dl></div>
      <div className="ticket-perforation" aria-hidden="true"><span /><i /><span /></div><div className="ticket-stub"><div className="flex items-center justify-between gap-4"><span className="text-sm font-bold">QPASSA TICKET</span><AppIcon name="ticket" size={22} /></div><TicketQr value={ticket.qr_code} /><p className="ticket-reference">{ticket.id}</p><p className="ticket-stub-note">Ticket status is verified by QPassa.</p></div>
    </article><aside className={`${panel} space-y-4`}><h2 className="text-xl font-bold">Ticket details</h2><p className={muted}>Order {order.id}</p><OrderStatus status={ticketStatus} /><button type="button" className="white-action w-full" onClick={() => void downloadTicketPdf(order, ticket)}>Download ticket PDF</button><NavLink className="secondary-action" to={`/orders/${order.id}`}>View order details →</NavLink><NavLink className="secondary-action" to="/help">Ticket help</NavLink></aside>
  </div></AccountPage>;
}

export function SavedPage() {
  const navigate = useNavigate();
  const { user } = useAuth();
  const data = useAttendeeData();
  if (!user) return <AccountPage title="Saved events" description="Events saved to your QPassa account."><SignInNotice /></AccountPage>;
  const selected = [...data.events.filter(event => data.favoriteEventIds.includes(event.id))].sort((a, b) => {
    const aStart = getEventStartTimestamp(a.date, a.time);
    const bStart = getEventStartTimestamp(b.date, b.time);
    const aUpcoming = Number.isFinite(aStart) && !hasEventEnded(a.date, a.time, a.endTime, Date.now(), a.endDate);
    const bUpcoming = Number.isFinite(bStart) && !hasEventEnded(b.date, b.time, b.endTime, Date.now(), b.endDate);
    if (aUpcoming !== bUpcoming) return aUpcoming ? -1 : 1;
    if (aStart !== bStart) return aUpcoming ? aStart - bStart : bStart - aStart;
    return a.title.localeCompare(b.title);
  });
  return <AccountPage title="Saved events" description="Your saved events, synced with your QPassa account.">{selected.length ? <div className="events-grid">{selected.map(event => <EventCard key={event.id} event={event} favorite onFavorite={() => { void data.toggleFavorite(event.id); }} onOpen={() => navigate(eventPath(event, data.events))} />)}</div> : <Empty title="No saved events yet.">Save an event to keep it here for later.</Empty>}</AccountPage>;
}

type HelpQuestion = { question: string; paragraphs?: string[]; bullets?: string[]; steps?: string[]; afterSteps?: string[] };

const helpSections: { title: string; questions: HelpQuestion[] }[] = [
  { title: 'Getting Started', questions: [
    { question: 'What is QPassa?', paragraphs: ['QPassa is a digital event discovery and ticketing platform that helps people discover published events, connect with organizers and access eligible tickets.'] },
    { question: 'What can I find on QPassa?', paragraphs: ['You can explore concerts, festivals, sports events, conferences and other published experiences.'] },
    { question: 'Do I need an account to browse events?', paragraphs: ['No. Public visitors can browse published events and organizer profiles without signing in.'] },
    { question: 'Do I need an account to reserve a ticket?', paragraphs: ['Yes. You must sign in to reserve an eligible free ticket.'] },
    { question: 'Who can create a QPassa account?', paragraphs: ['Individuals aged 18 and above can register for a QPassa account.'] },
  ] },
  { title: 'Discovering Events', questions: [
    { question: 'How do I find an event?', paragraphs: ['Visit the event discovery page and explore available events. You can search and filter by available categories, dates, prices, venues and other event information.'] },
    { question: "How do I find an event's location?", paragraphs: ['Open the event details page to view its venue information and available map or directions links.'] },
    { question: 'Who provides event information?', paragraphs: ['Event information is supplied by the event organizer. Check the event details and organizer profile before making arrangements.'] },
    { question: 'Can I follow an organizer?', paragraphs: ['Yes. Registered attendees can follow organizers and access their profiles and published events.'] },
    { question: 'Can I save an event?', paragraphs: ['Yes. Sign in and use the available save feature to keep track of events that interest you.'] },
  ] },
  { title: 'Tickets and Reservations', questions: [
    { question: 'Can I reserve tickets on QPassa?', paragraphs: ['Yes. QPassa currently supports reservations for eligible free ticket categories.'] },
    { question: 'How do I reserve a free ticket?', paragraphs: ['Follow these steps:'], steps: ['Sign in to your QPassa account.', 'Open the event you want to attend.', 'Select an eligible free ticket category.', 'Enter the required attendee information.', 'Submit your reservation.'], afterSteps: ['You will receive a confirmation when the reservation is successfully completed.'] },
    { question: 'Are paid tickets available through the public checkout?', paragraphs: ['Not currently. The public attendee checkout currently supports free tickets only. Paid ticket purchasing through the public attendee checkout is not yet operational.'] },
    { question: 'Why can I see a ticket price but cannot purchase the ticket?', paragraphs: ['Some events may display paid ticket categories even though paid attendee checkout is not yet available. Only eligible zero-price tickets can currently be reserved through the public checkout.'] },
    { question: 'How many free tickets can I reserve?', paragraphs: ['The event organizer sets the maximum number of free ticket reservations allowed per QPassa account. Your limit and remaining reservations are shown during checkout. Reservations require a verified account email and are subject to ticket availability.'] },
    { question: 'Where can I find my tickets?', paragraphs: ['Sign in to your QPassa account and open your account’s orders or tickets section.'] },
    { question: 'Does every reservation automatically create a ticket?', paragraphs: ['A ticket is created after the reservation is successfully processed and confirmed by the platform.'] },
    { question: 'What is a ticket QR code?', paragraphs: ['A QR code is a digital reference used by event staff to validate a ticket through the available check-in process.'] },
    { question: 'Can I reuse a ticket QR code?', paragraphs: ['No. A ticket that has already been used should not be treated as valid for another admission.'] },
  ] },
  { title: 'Event Entry and Attendance', questions: [
    { question: 'What should I show at the entrance?', paragraphs: ['Present your issued QPassa ticket and its QR code according to the event’s admission instructions.'] },
    { question: 'What do ticket statuses mean?', bullets: ['Valid: The ticket is currently eligible for validation.', 'Used: The ticket has already been checked in.', 'Cancelled: The ticket is no longer valid for admission.'] },
    { question: 'What if my ticket is rejected?', paragraphs: ['Contact the event organizer or event staff and provide your ticket details. You can also contact QPassa support if you believe there is a platform-related issue.'] },
    { question: 'Can I transfer my ticket?', paragraphs: ['Ticket transfers depend on the applicable event conditions and supported platform functionality. Contact the organizer before attempting to transfer a ticket.'] },
  ] },
  { title: 'Event Changes and Refunds', questions: [
    { question: 'Who is responsible for event changes?', paragraphs: ['The event organizer is responsible for managing and communicating changes to their event.'] },
    { question: 'What happens if an event is cancelled?', paragraphs: ['The event organizer is responsible for communicating the cancellation and applicable arrangements.'] },
    { question: 'Who handles refunds?', paragraphs: ['The event organizer handles refunds under the applicable event-specific conditions and applicable law.'] },
    { question: 'How can I request a refund?', paragraphs: ['Contact the event organizer using the official contact information available for the event. If you need assistance with a complaint or communication issue, contact QPassa support.'] },
    { question: 'Does QPassa automatically process refunds?', paragraphs: ['No. QPassa’s current public attendee experience does not provide an automated refund-processing service.'] },
    { question: 'Where can I read an event’s refund policy?', paragraphs: ['Check the event details page for any refund conditions provided by the organizer. Contact the organizer if you need clarification.'] },
  ] },
  { title: 'Accounts and Security', questions: [
    { question: 'How do I create an account?', paragraphs: ['Select the registration option and follow the instructions to provide the required account information.'] },
    { question: 'Can I sign in using Google?', paragraphs: ['Yes. Google OAuth is available as a sign-in option.'] },
    { question: 'I forgot my password. What should I do?', paragraphs: ['Use the password recovery option available on the sign-in page.'] },
    { question: 'Can I update my profile?', paragraphs: ['Registered attendees can manage available profile information, including their name and phone number.'] },
    { question: 'How do I keep my account secure?', paragraphs: ['Use a strong password, keep your credentials private and never share authentication codes.'] },
    { question: 'What should I do if someone accesses my account without permission?', paragraphs: ['Contact QPassa support as soon as possible and explain what happened.'] },
  ] },
  { title: 'Organizers', questions: [
    { question: 'Who can use the organizer dashboard?', paragraphs: ['Approved and appropriately authorized organizers can access the organizer workspace.'] },
    { question: 'What can organizers do on QPassa?', paragraphs: ['Approved organizers can:'], bullets: ['Create and manage event listings.', 'Configure free ticket categories and inventory.', 'Review reservations and attendee information for their events.', 'Manage event settings and request cancellation review.'] },
    { question: 'Can organizers publish their own events?', paragraphs: ['Organizers with the appropriate access can use the event management workflow to create and manage event listings.'] },
    { question: 'Who is responsible for event information?', paragraphs: ['The organizer is responsible for the accuracy of information published about their event.'] },
    { question: 'Who handles event refunds?', paragraphs: ['The organizer handles refunds under the applicable event-specific conditions and applicable law.'] },
  ] },
  { title: 'Privacy and Personal Information', questions: [
    { question: 'What information does QPassa collect?', paragraphs: ['Depending on your use of the platform, information may include account details, saved events, organizer follows, reservation information, ticket details and technical preferences.'] },
    { question: 'Does QPassa share my information?', paragraphs: ['Relevant reservation information may be shared with the organizer of the event you reserve. QPassa also uses technology providers to operate the platform and restricts access according to operational responsibilities.'] },
    { question: 'How can I request access to my information?', paragraphs: ['Email support@qpassa.com with the details of your privacy request.'] },
    { question: 'How can I report a privacy concern?', paragraphs: ['Email support@qpassa.com with a description of the concern. Do not include passwords or authentication codes.'] },
  ] },
  { title: 'Contact and Support', questions: [
    { question: 'How can I contact QPassa?', paragraphs: ['Email support@qpassa.com or visit https://qpassa.events. For event-specific questions, you can also contact the organizer listed on the event page.'] },
    { question: 'What should I include when contacting support?', paragraphs: ['Please provide:'], bullets: ['Your full name.', 'Your registered email address.', 'The event name, if relevant.', 'Your ticket or reservation reference, if applicable.', 'A description of the problem.', 'Never send your password or authentication codes.'] },
  ] },
];

export function HelpPage() {
  return <AccountPage title="Help Centre" description="Welcome to QPassa Support." back="/">
    <div className="mx-auto max-w-6xl space-y-7">
      <section className={panel}>
        <h2 className="text-2xl font-bold">Welcome to QPassa Support</h2>
        <p className={`${muted} mt-3 text-base`}>Have a question? We’re here to help you discover events, manage your account and access your tickets.</p>
      </section>
      {helpSections.map((section, sectionIndex) => <section className="space-y-3" key={section.title}>
        <h2 className="text-2xl font-bold">{sectionIndex + 1}. {section.title}</h2>
        {section.questions.map(item => <details className={panel} key={item.question}>
          <summary className="flex min-h-11 cursor-pointer items-center font-bold">{item.question}</summary>
          <div className={`${muted} mt-3 space-y-3`}>
            {item.paragraphs?.map((paragraph, index) => <p key={index}>{paragraph}</p>)}
            {item.bullets && <ul className="list-disc space-y-2 pl-6">{item.bullets.map(bullet => <li key={bullet}>{bullet}</li>)}</ul>}
            {item.steps && <ol className="list-decimal space-y-2 pl-6">{item.steps.map(step => <li key={step}>{step}</li>)}</ol>}
            {item.afterSteps?.map((paragraph, index) => <p key={index}>{paragraph}</p>)}
          </div>
        </details>)}
      </section>)}
      <section className={`${panel} text-center`}>
        <h2 className="text-2xl font-bold">Still need help?</h2>
        <p className={`${muted} mt-3`}>Contact QPassa Support. We’re here to help you discover and experience what’s happening.</p>
        <NavLink to="/contact" className="white-action mx-auto mt-5 w-fit">Contact support</NavLink>
      </section>
    </div>
  </AccountPage>;
}

export function ContactPage() {
  const { organizers } = useAttendeeData();
  const [supportEmail, setSupportEmail] = useState('');
  const [supportPhone, setSupportPhone] = useState('');
  useEffect(() => {
    void supabase.rpc('get_public_platform_checkout_settings').then(({ data }) => {
      const settings = Array.isArray(data) ? data[0] : data;
      if (settings) { setSupportEmail(settings.support_email ?? ''); setSupportPhone(settings.support_phone ?? ''); }
    });
  }, []);
  return <AccountPage title="Contact" description="Contact QPassa or an event organiser."><div className={panel}><p className={muted}>For event, order, or ticket questions, contact the organiser listed on the event page.</p><div className="mt-5 flex flex-wrap gap-3">{supportEmail && <a className="white-action" href={`mailto:${supportEmail}`}>Email QPassa support</a>}{supportPhone && <a className="secondary-action" href={`tel:${supportPhone}`}>Call QPassa support</a>}</div><NavLink to="/organizers" className="white-action mt-5 w-fit">Browse organisers →</NavLink><p className={`${muted} mt-5`}>{organizers.length} organisers currently have published events.</p></div></AccountPage>;
}

export function AboutPage() {
  const features = [
    ['Discover events', 'Explore published events, browse categories, search for experiences and find information about upcoming activities.'],
    ['Connect with organizers', 'Discover event organizers, explore their profiles and follow the organizers whose events interest you.'],
    ['Reserve tickets', 'Create an account, reserve eligible free tickets and access your issued tickets directly through your QPassa account.'],
    ['Manage events', 'Organizers can use dedicated tools to publish and manage event information, configure ticket categories and inventory, and oversee event operations.'],
    ['Support event operations', 'QPassa provides workspaces for approved event organizers and platform administrators.'],
  ];

  return <AccountPage title="About QPassa" description="Moments worth showing up for." back="/">
    <div className="mx-auto max-w-6xl space-y-6">
      <section className={panel}>
        <p className="profile-eyebrow">QPASSA EVENT PLATFORM</p>
        <p className={`${muted} mt-4 text-base sm:text-lg`}>QPassa is a digital event discovery and ticketing platform that connects people with the events, experiences and organizers that bring communities together.</p>
        <p className={`${muted} mt-4 text-base sm:text-lg`}>From concerts and festivals to sports, conferences and cultural experiences, QPassa makes it easier to discover what's happening and explore the events around you.</p>
      </section>

      <section className={panel}>
        <h2 className="text-2xl font-bold sm:text-3xl">Our purpose</h2>
        <p className={`${muted} mt-4 text-base`}>Finding something worth attending should be simple.</p>
        <p className={`${muted} mt-3 text-base`}>Events bring people together, create memories and connect communities. Yet discovering events and accessing reliable information can often be difficult.</p>
        <p className={`${muted} mt-3 text-base`}>QPassa aims to make that experience more organized and accessible through one digital platform.</p>
      </section>

      <section>
        <h2 className="mb-4 text-2xl font-bold sm:text-3xl">What you can do with QPassa</h2>
        <div className="grid gap-4 md:grid-cols-2">
          {features.map(([title, description]) => <article className={panel} key={title}>
            <h3 className="text-xl font-bold">{title}</h3>
            <p className={`${muted} mt-3`}>{description}</p>
          </article>)}
        </div>
      </section>

      <div className="grid gap-4 md:grid-cols-2">
        <section className={panel}><h2 className="text-2xl font-bold">Our mission</h2><p className={`${muted} mt-3 text-base`}>To simplify event discovery and improve how people connect with live experiences.</p></section>
        <section className={panel}><h2 className="text-2xl font-bold">Our vision</h2><p className={`${muted} mt-3 text-base`}>To become a trusted platform connecting people, events and entertainment communities across Africa.</p></section>
      </div>

      <section className={panel}>
        <h2 className="text-2xl font-bold sm:text-3xl">Starting in Burundi</h2>
        <p className={`${muted} mt-3 text-base`}>QPassa is positioned around Burundi's event and entertainment ecosystem, with a long-term ambition to support a more connected African events industry.</p>
      </section>

      <section className={`${panel} text-center`}>
        <h2 className="text-2xl font-bold sm:text-3xl">Be part of what's happening</h2>
        <p className={`${muted} mx-auto mt-3 max-w-3xl text-base`}>Whether you're looking for your next experience or organizing an event, QPassa is built to bring people and opportunities closer together.</p>
        <p className="mt-6 text-lg font-bold tracking-wide">Discover. Book. Experience.</p>
        <p className={`${muted} mt-2`}>QPassa — Your pass to what's happening.</p>
        <NavLink className="white-action mx-auto mt-6 w-fit" to="/events">Discover events</NavLink>
      </section>
    </div>
  </AccountPage>;
}

export function OrganizerPage() {
  const { organizerName } = useParams();
  const data = useAttendeeData();
  const organizerKey = organizerName || '';
  const organizer = data.organizers.find(item => item.id === organizerKey || organizerPath(item, data.organizers).split('/').pop() === organizerKey || item.name.toLowerCase() === organizerKey.toLowerCase());
  if (!organizer) return <AccountPage title="Organiser not found" description="This organiser is not currently listed." back="/organizers"><NavLink className="white-action w-fit" to="/organizers">Browse organisers</NavLink></AccountPage>;
  const following = data.followedOrganizerIds.includes(organizer.id);
  const upcoming = data.events.filter(event => event.organizerId === organizer.id);
  return <AccountPage title="Organiser" description="Events and information from this organiser." back="/organizers"><section className={`${panel} organizer-profile-hero flex flex-wrap items-center justify-between gap-6`}><div className="organizer-profile-identity"><span className={`avatar organizer-avatar organizer-profile-avatar ${organizer.logo ? 'has-image' : 'is-placeholder'}`} role="img" aria-label={`${organizer.name} logo`} style={{ backgroundColor: organizer.color }}>{organizer.logo ? <img src={organizer.logo} alt="" /> : <span aria-hidden="true">{organizer.name.trim().split(/\s+/).slice(0, 2).map(part => part[0]).join('') || 'Q'}</span>}</span><div className="min-w-0"><p className="profile-eyebrow">QPASSA ORGANISER</p><h2 className="text-2xl font-bold sm:text-3xl">{organizer.name}</h2><p className={`${muted} mt-2`}>{organizer.city || ''} · {organizer.events}</p></div></div><button className={following ? 'secondary-action' : 'white-action'} aria-pressed={following} onClick={() => { void data.toggleFollow(organizer.id); }}>{following ? 'Following' : 'Follow organiser'}</button></section>{organizer.description && <p className={`${muted} mt-5`}>{organizer.description}</p>}<h2 className="mt-8 text-2xl font-bold">Published events</h2>{upcoming.length ? <div className="mt-5 grid gap-5 md:grid-cols-2 xl:grid-cols-3">{upcoming.map(event => <article className={panel} key={event.id}><h3 className="text-2xl font-bold">{event.title}</h3><p className={`${muted} mt-3`}>{event.date} · {event.time}</p><p className={`${muted} mt-1`}>{event.location}</p><NavLink className="white-action mt-5" to={eventPath(event, data.events)}>Explore event →</NavLink></article>)}</div> : <div className="mt-5"><Empty title="No published events.">This organiser has no events available right now.</Empty></div>}</AccountPage>;
}
