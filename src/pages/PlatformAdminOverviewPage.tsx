import { useCallback, useEffect, useState } from 'react'
import { AlertTriangle, ArrowUpRight, Building2, CalendarDays, CheckCircle2, Clock3, DollarSign, RefreshCw, ShieldCheck, Ticket, Users } from 'lucide-react'
import { useAuth } from '../context/AuthContext'
import { supabase } from '../lib/supabase'
import { fetchAllRows } from '../lib/supabasePagination'
import StatusBadge from '../components/StatusBadge'

type Metrics = {
  users: number
  organizers: number
  pendingApplications: number
  pendingVerifications: number
  verifiedOrganizations: number
  publishedEvents: number
  upcomingEvents: number
  ticketSales: number
  ticketsSold: number
}

type Activity = { id: string; action: string; entity_type: string; entity_id: string | null; created_at: string }

const emptyMetrics: Metrics = {
  users: 0,
  organizers: 0,
  pendingApplications: 0,
  pendingVerifications: 0,
  verifiedOrganizations: 0,
  publishedEvents: 0,
  upcomingEvents: 0,
  ticketSales: 0,
  ticketsSold: 0,
}

function MetricCard({ label, value, icon: Icon, detail }: { label: string; value: string; icon: typeof Users; detail?: string }) {
  return <article className="rounded-2xl border p-5" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
    <div className="flex items-center justify-between gap-3"><span className="flex h-10 w-10 items-center justify-center rounded-xl" style={{ background: 'var(--muted)', color: 'var(--primary)' }}><Icon size={18} /></span><span className="text-[10px] font-bold uppercase tracking-[.15em]" style={{ color: 'var(--muted-foreground)' }}>Live</span></div>
    <p className="mt-4 text-2xl font-black" style={{ fontFamily: 'Outfit, sans-serif' }}>{value}</p>
    <p className="mt-1 text-sm font-semibold">{label}</p>
    {detail && <p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{detail}</p>}
  </article>
}

export default function PlatformAdminOverviewPage({ refreshKey, onNavigate }: { refreshKey: number; onNavigate: (section: 'applications' | 'verification' | 'audit') => void }) {
  const { isPlatformAdmin } = useAuth()
  const [metrics, setMetrics] = useState<Metrics | null>(null)
  const [activity, setActivity] = useState<Activity[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [activityError, setActivityError] = useState('')
  const [lastUpdated, setLastUpdated] = useState<Date | null>(null)

  const load = useCallback(async () => {
    if (!isPlatformAdmin) return
    setLoading(true)
    setError('')
    setActivityError('')
    try {
      const today = new Date().toISOString().slice(0, 10)
      const [users, organizers, applications, pendingVerifications, verified, published, upcoming, orders, recentActivity] = await Promise.all([
        supabase.from('profiles').select('id', { count: 'exact', head: true }),
        supabase.from('organizers').select('id', { count: 'exact', head: true }),
        supabase.from('organizer_applications').select('id', { count: 'exact', head: true }).eq('status', 'pending'),
        supabase.from('organizers').select('id', { count: 'exact', head: true }).or('verification_status.eq.pending,verification_status.eq.pending_review'),
        supabase.from('organizers').select('id', { count: 'exact', head: true }).or('verified.eq.true,verification_status.eq.verified'),
        supabase.from('events').select('id', { count: 'exact', head: true }).eq('status', 'published'),
        supabase.from('events').select('id', { count: 'exact', head: true }).eq('status', 'published').gte('date', today),
        fetchAllRows((from, to) => supabase.from('orders').select('total, status, order_items(quantity)').eq('status', 'confirmed').range(from, to)),
        supabase.from('platform_audit_events').select('id, action, entity_type, entity_id, created_at').order('created_at', { ascending: false }).limit(8),
      ])

      const countErrors = [users.error, organizers.error, applications.error, pendingVerifications.error, verified.error, published.error, upcoming.error].filter(Boolean)
      if (countErrors.length) throw new Error(countErrors.map(item => item?.message).join(' · '))

      const confirmedOrders = orders as Array<{ total?: number | null; order_items?: Array<{ quantity?: number | null }> | null }>
      setMetrics({
        users: users.count ?? 0,
        organizers: organizers.count ?? 0,
        pendingApplications: applications.count ?? 0,
        pendingVerifications: pendingVerifications.count ?? 0,
        verifiedOrganizations: verified.count ?? 0,
        publishedEvents: published.count ?? 0,
        upcomingEvents: upcoming.count ?? 0,
        ticketSales: confirmedOrders.reduce((sum, order) => sum + (Number(order.total) || 0), 0),
        ticketsSold: confirmedOrders.reduce((sum, order) => sum + (order.order_items ?? []).reduce((quantity, item) => quantity + (Number(item.quantity) || 0), 0), 0),
      })
      if (recentActivity.error) {
        setActivity([])
        setActivityError(recentActivity.error.message)
      } else {
        setActivity((recentActivity.data ?? []) as Activity[])
      }
      setLastUpdated(new Date())
    } catch (loadError) {
      setError(loadError instanceof Error ? loadError.message : 'Unable to load platform metrics.')
      setMetrics(null)
      setActivity([])
    } finally {
      setLoading(false)
    }
  }, [isPlatformAdmin])

  useEffect(() => { void load() }, [load, refreshKey])

  if (!isPlatformAdmin) return <p role="alert" className="rounded-xl border p-4 text-sm">Platform administrator access is required.</p>

  const cards = metrics ? [
    { label: 'Registered users', value: metrics.users.toLocaleString(), icon: Users },
    { label: 'Organisations', value: metrics.organizers.toLocaleString(), icon: Building2 },
    { label: 'Pending applications', value: metrics.pendingApplications.toLocaleString(), icon: Clock3, detail: 'Awaiting platform review' },
    { label: 'Pending verifications', value: metrics.pendingVerifications.toLocaleString(), icon: ShieldCheck, detail: 'Awaiting document review' },
    { label: 'Verified organisations', value: metrics.verifiedOrganizations.toLocaleString(), icon: CheckCircle2 },
    { label: 'Published events', value: metrics.publishedEvents.toLocaleString(), icon: CalendarDays },
    { label: 'Upcoming events', value: metrics.upcomingEvents.toLocaleString(), icon: ArrowUpRight, detail: 'Published, dated today or later' },
    { label: 'Confirmed ticket sales', value: `BIF ${Math.round(metrics.ticketSales).toLocaleString()}`, icon: DollarSign, detail: 'Confirmed order totals' },
    { label: 'Tickets sold', value: metrics.ticketsSold.toLocaleString(), icon: Ticket, detail: 'Quantity from confirmed orders' },
  ] : []

  return <div className="space-y-6">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <div><p className="text-xs font-semibold" style={{ color: 'var(--muted-foreground)' }}>Platform-wide counts and confirmed sales from Supabase.</p>{lastUpdated && <p className="mt-1 text-[11px]" style={{ color: 'var(--muted-foreground)' }}>Updated {lastUpdated.toLocaleString()}</p>}</div>
      <button type="button" onClick={() => void load()} disabled={loading} className="inline-flex items-center gap-2 rounded-xl border px-3 py-2 text-sm font-semibold disabled:opacity-50" style={{ borderColor: 'var(--border)' }}><RefreshCw size={15} className={loading ? 'animate-spin' : ''} />Refresh</button>
    </div>

    {error && <div role="alert" className="rounded-xl border border-red-500/30 bg-red-500/10 p-4 text-sm text-red-200"><strong>Metrics could not be loaded.</strong><p className="mt-1">{error}</p></div>}
    {loading && !metrics ? <div role="status" className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">{Array.from({ length: 8 }, (_, index) => <div key={index} className="h-36 animate-pulse rounded-2xl border" style={{ background: 'var(--card)', borderColor: 'var(--border)' }} />)}</div> : null}
    {metrics && <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">{cards.map(card => <MetricCard key={card.label} {...card} />)}</div>}

    {metrics && (metrics.pendingApplications > 0) && <section className="flex flex-col gap-4 rounded-2xl border border-amber-400/30 bg-amber-400/10 p-5 sm:flex-row sm:items-center sm:justify-between">
      <div className="flex items-start gap-3"><AlertTriangle size={18} className="mt-0.5 shrink-0 text-amber-300" /><div><h3 className="font-bold">Applications need review</h3><p className="mt-1 text-sm text-amber-100/80">{metrics.pendingApplications.toLocaleString()} submitted application{metrics.pendingApplications === 1 ? '' : 's'} are waiting for a decision.</p></div></div>
      <button type="button" onClick={() => onNavigate('applications')} className="shrink-0 rounded-xl px-4 py-2.5 text-sm font-bold" style={{ background: 'var(--primary)', color: '#17100a' }}>Review applications</button>
    </section>}
    {metrics && (metrics.pendingVerifications > 0) && <section className="flex flex-col gap-4 rounded-2xl border border-sky-400/30 bg-sky-400/10 p-5 sm:flex-row sm:items-center sm:justify-between">
      <div className="flex items-start gap-3"><AlertTriangle size={18} className="mt-0.5 shrink-0 text-sky-300" /><div><h3 className="font-bold">Verification reviews need attention</h3><p className="mt-1 text-sm text-sky-100/80">{metrics.pendingVerifications.toLocaleString()} organisation{metrics.pendingVerifications === 1 ? '' : 's'} are waiting for verification review.</p></div></div>
      <button type="button" onClick={() => onNavigate('verification')} className="shrink-0 rounded-xl px-4 py-2.5 text-sm font-bold" style={{ background: 'var(--primary)', color: '#17100a' }}>Review verification</button>
    </section>}

    <section className="overflow-hidden rounded-2xl border" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
      <div className="flex flex-wrap items-center justify-between gap-3 border-b px-5 py-4" style={{ borderColor: 'var(--border)' }}><div><h3 className="font-bold">Recent platform activity</h3><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>Latest recorded administrative audit events.</p></div><button type="button" onClick={() => onNavigate('audit')} className="text-xs font-bold" style={{ color: 'var(--primary)' }}>Open audit logs</button></div>
      {activityError && <p className="px-5 py-4 text-sm text-amber-200" role="status">Audit activity is unavailable: {activityError}</p>}
      {!activityError && activity.length === 0 && !loading && <p className="px-5 py-10 text-center text-sm" style={{ color: 'var(--muted-foreground)' }}>No recorded platform activity yet.</p>}
      {activity.length > 0 && <div className="divide-y" style={{ borderColor: 'var(--border)' }}>{activity.map(item => <article key={item.id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-4"><div className="min-w-0"><p className="truncate text-sm font-semibold">{item.action.replace(/_/g, ' ')}</p><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{item.entity_type}{item.entity_id ? ` · ${item.entity_id}` : ''}</p></div><div className="flex items-center gap-3"><StatusBadge label={item.entity_type} /><time className="text-xs" style={{ color: 'var(--muted-foreground)' }}>{new Date(item.created_at).toLocaleString()}</time></div></article>)}</div>}
    </section>
  </div>
}