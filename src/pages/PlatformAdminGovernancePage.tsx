import { useCallback, useEffect, useMemo, useState } from 'react'
import { ExternalLink, FileCheck2, History, RefreshCw, Search, ShieldCheck } from 'lucide-react'
import { useAuth } from '../context/AuthContext'
import { supabase } from '../lib/supabase'
import StatusBadge from '../components/StatusBadge'

type GovernanceView = 'applications' | 'verification' | 'requests' | 'audit'
type ApplicationStatus = 'draft' | 'pending' | 'approved' | 'rejected' | 'changes_requested'
type Application = {
  id: string
  applicant_user_id: string
  organizer_id: string | null
  is_reapplication: boolean
  organization_type: string
  legal_name: string | null
  public_name: string
  description: string | null
  organization_email: string | null
  organization_phone: string | null
  country: string | null
  city: string | null
  address: string | null
  website: string | null
  social_links: Record<string, string> | null
  applicant_name: string | null
  applicant_position: string | null
  applicant_phone: string | null
  declaration_accepted_at: string | null
  application_data: Record<string, unknown> | null
  status: ApplicationStatus
  submitted_at: string | null
  reviewed_at: string | null
  reviewed_by: string | null
  rejection_reason: string | null
  internal_notes: string | null
  created_at: string
}
type ProfileRow = { id: string; full_name: string | null; email: string | null; phone: string | null }
type ApplicationReview = { id: string; application_id: string; reviewer_id: string; action: string; previous_status: string | null; new_status: string; reason: string | null; internal_notes: string | null; created_at: string }
type Organization = { id: string; user_id: string; name: string; public_name: string | null; legal_name: string | null; organization_type: string | null; account_status: string | null; verification_status: string | null; verified: boolean | null; verification_requested_at: string | null; verification_reviewed_at: string | null; verification_reviewed_by: string | null; verification_note: string | null; city: string | null; country: string | null; address: string | null; phone: string | null; website: string | null; created_at: string }
type OrganizationDocument = { id: string; organizer_id: string; application_id: string | null; document_type: string; storage_path: string; original_filename: string | null; mime_type: string | null; file_size: number | null; status: string; review_notes: string | null; uploaded_at: string; reviewed_at: string | null }
type VerificationReview = { id: string; organizer_id: string; reviewer_id: string; action: string; previous_status: string | null; new_status: string; reason: string | null; created_at: string }
type AuditRow = { id: string; actor_user_id: string | null; action: string; entity_type: string; entity_id: string | null; organization_id: string | null; event_id: string | null; metadata: Record<string, unknown>; created_at: string }
type AccountDeletionRequest = { id: string; requester_email: string; reason: string | null; status: 'pending' | 'in_progress' | 'completed' | 'rejected'; created_at: string; review_note: string | null }
type EventCancellationRequest = { id: string; event_id: string; organizer_id: string; reason: string; status: string; created_at: string; events?: { title: string | null } | null; organizers?: { name: string | null } | null }

const controlClass = 'rounded-xl border px-3 py-2.5 text-sm outline-none'
const controlStyle = { background: 'var(--muted)', borderColor: 'var(--border)', color: 'var(--foreground)' }

function Panel({ children, className = '', style }: { children: React.ReactNode; className?: string; style?: React.CSSProperties }) {
  return <section className={`rounded-2xl border ${className}`} style={{ background: 'var(--card)', borderColor: 'var(--border)', ...style }}>{children}</section>
}

function DateText({ value }: { value: string | null | undefined }) {
  return <>{value ? new Date(value).toLocaleString() : '—'}</>
}

function DecisionButton({ children, disabled, tone, onClick }: { children: React.ReactNode; disabled: boolean; tone: 'approve' | 'danger' | 'neutral'; onClick: () => void }) {
  const styles = tone === 'approve'
    ? { background: 'rgba(34,197,94,.14)', color: '#86efac' }
    : tone === 'danger'
      ? { background: 'rgba(239,68,68,.14)', color: '#fca5a5' }
      : { background: 'var(--muted)', color: 'var(--foreground)' }
  return <button type="button" disabled={disabled} onClick={onClick} className="rounded-xl px-3 py-2 text-xs font-bold disabled:cursor-not-allowed disabled:opacity-50" style={styles}>{children}</button>
}

export default function PlatformAdminGovernancePage({ view, refreshKey }: { view: GovernanceView; refreshKey: number }) {
  const { isPlatformAdmin } = useAuth()
  const [applications, setApplications] = useState<Application[]>([])
  const [profiles, setProfiles] = useState<Record<string, ProfileRow>>({})
  const [applicationReviews, setApplicationReviews] = useState<ApplicationReview[]>([])
  const [organizations, setOrganizations] = useState<Organization[]>([])
  const [documents, setDocuments] = useState<OrganizationDocument[]>([])
  const [verificationReviews, setVerificationReviews] = useState<VerificationReview[]>([])
  const [auditRows, setAuditRows] = useState<AuditRow[]>([])
  const [deletionRequests, setDeletionRequests] = useState<AccountDeletionRequest[]>([])
  const [cancellationRequests, setCancellationRequests] = useState<EventCancellationRequest[]>([])
  const [selectedId, setSelectedId] = useState('')
  const [search, setSearch] = useState('')
  const [statusFilter, setStatusFilter] = useState('pending')
  const [typeFilter, setTypeFilter] = useState('all')
  const [reason, setReason] = useState('')
  const [internalNotes, setInternalNotes] = useState('')
  const [busy, setBusy] = useState('')
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [signedLinks, setSignedLinks] = useState<Record<string, string>>({})

  const loadApplications = useCallback(async () => {
    const [{ data: applicationData, error: applicationError }, { data: reviewData, error: reviewError }] = await Promise.all([
      supabase.from('organizer_applications').select('*').order('submitted_at', { ascending: false }),
      supabase.from('organizer_application_reviews').select('*').order('created_at', { ascending: false }),
    ])
    if (applicationError) throw applicationError
    if (reviewError) throw reviewError
    const rows = (applicationData ?? []) as Application[]
    const userIds = [...new Set(rows.map(row => row.applicant_user_id))]
    const { data: profileData, error: profileError } = userIds.length
      ? await supabase.from('profiles').select('id, full_name, email, phone').in('id', userIds)
      : { data: [], error: null }
    if (profileError) throw profileError
    setApplications(rows)
    setApplicationReviews((reviewData ?? []) as ApplicationReview[])
    setProfiles(Object.fromEntries(((profileData ?? []) as ProfileRow[]).map(row => [row.id, row])))
    if (!selectedId && rows.length) setSelectedId(rows[0].id)
  }, [selectedId])

  const loadVerifications = useCallback(async () => {
    const [{ data: organizationData, error: organizationError }, { data: documentData, error: documentError }, { data: reviewData, error: reviewError }] = await Promise.all([
      supabase.from('organizers').select('id, user_id, name, public_name, legal_name, organization_type, account_status, verification_status, verified, verification_requested_at, verification_reviewed_at, verification_reviewed_by, verification_note, city, country, address, phone, website, created_at').order('verification_requested_at', { ascending: false }),
      supabase.from('organizer_documents').select('*').order('uploaded_at', { ascending: false }),
      supabase.from('organizer_verification_reviews').select('*').order('created_at', { ascending: false }),
    ])
    if (organizationError) throw organizationError
    if (documentError) throw documentError
    if (reviewError) throw reviewError
    const orgRows = (organizationData ?? []) as Organization[]
    const userIds = [...new Set(orgRows.map(row => row.user_id))]
    const { data: profileData, error: profileError } = userIds.length
      ? await supabase.from('profiles').select('id, full_name, email, phone').in('id', userIds)
      : { data: [], error: null }
    if (profileError) throw profileError
    setOrganizations(orgRows)
    setDocuments((documentData ?? []) as OrganizationDocument[])
    setVerificationReviews((reviewData ?? []) as VerificationReview[])
    setProfiles(Object.fromEntries(((profileData ?? []) as ProfileRow[]).map(row => [row.id, row])))
    if (!selectedId && orgRows.length) setSelectedId(orgRows[0].id)
  }, [selectedId])

  const loadAudit = useCallback(async () => {
    const { data, error: queryError } = await supabase.from('platform_audit_events').select('*').order('created_at', { ascending: false }).limit(200)
    if (queryError) throw queryError
    const rows = (data ?? []) as AuditRow[]
    const actorIds = [...new Set(rows.map(row => row.actor_user_id).filter((id): id is string => Boolean(id)))]
    const { data: profileData, error: profileError } = actorIds.length
      ? await supabase.from('profiles').select('id, full_name, email, phone').in('id', actorIds)
      : { data: [], error: null }
    if (profileError) throw profileError
    setAuditRows(rows)
    setProfiles(Object.fromEntries(((profileData ?? []) as ProfileRow[]).map(row => [row.id, row])))
  }, [])

  const loadRequests = useCallback(async () => {
    const [{ data: deletionData, error: deletionError }, { data: cancellationData, error: cancellationError }] = await Promise.all([
      (supabase as any).from('account_deletion_requests').select('*').order('created_at', { ascending: false }).limit(100),
      (supabase as any).from('organizer_event_cancellation_requests').select('*, events(title), organizers(name)').order('created_at', { ascending: false }).limit(100),
    ])
    if (deletionError) throw deletionError
    if (cancellationError) throw cancellationError
    setDeletionRequests((deletionData ?? []) as AccountDeletionRequest[])
    setCancellationRequests((cancellationData ?? []) as EventCancellationRequest[])
  }, [])

  const load = useCallback(async () => {
    if (!isPlatformAdmin) return
    setLoading(true)
    setError('')
    setNotice('')
    try {
      if (view === 'applications') await loadApplications()
      else if (view === 'verification') await loadVerifications()
      else if (view === 'requests') { await loadVerifications(); await loadRequests() }
      else await loadAudit()
    } catch (loadError) {
      setError(loadError instanceof Error ? loadError.message : 'Unable to load governance data.')
    } finally {
      setLoading(false)
    }
  }, [isPlatformAdmin, view, loadApplications, loadVerifications, loadRequests, loadAudit])

  useEffect(() => { void load() }, [load, refreshKey])
  useEffect(() => {
    setSelectedId('')
    setSearch('')
    setReason('')
    setInternalNotes('')
    setSignedLinks({})
  }, [view])

  const selectedApplication = applications.find(row => row.id === selectedId) ?? null
  const selectedOrganization = organizations.find(row => row.id === selectedId) ?? null
  const applicationTypes = useMemo(() => [...new Set(applications.map(row => row.organization_type).filter(Boolean))].sort(), [applications])
  const filteredApplications = useMemo(() => {
    const query = search.trim().toLowerCase()
    return applications.filter(row => {
      const person = profiles[row.applicant_user_id]
      const matchesSearch = !query || [row.public_name, row.legal_name, row.applicant_name, row.organization_email, row.organization_phone, person?.full_name, person?.email].some(value => value?.toLowerCase().includes(query))
      return matchesSearch && (statusFilter === 'all' || row.status === statusFilter) && (typeFilter === 'all' || row.organization_type === typeFilter)
    })
  }, [applications, profiles, search, statusFilter, typeFilter])
  const filteredOrganizations = useMemo(() => {
    const query = search.trim().toLowerCase()
    return organizations.filter(row => {
      const matchesSearch = !query || [row.name, row.public_name, row.legal_name, row.organization_type, row.city, row.country, profiles[row.user_id]?.full_name, profiles[row.user_id]?.email].some(value => value?.toLowerCase().includes(query))
      return matchesSearch && (statusFilter === 'all' || (row.verification_status ?? (row.verified ? 'verified' : 'not_submitted')) === statusFilter) && (typeFilter === 'all' || row.organization_type === typeFilter)
    })
  }, [organizations, profiles, search, statusFilter, typeFilter])

  const reviewApplication = async (decision: 'approved' | 'rejected' | 'changes_requested') => {
    if (!selectedApplication || busy) return
    if (decision !== 'approved' && !reason.trim()) { setError('A reason is required for this decision.'); return }
    const action = decision === 'changes_requested' ? 'request changes to' : decision
    if (!window.confirm(`Confirm ${action} the application for ${selectedApplication.public_name}?`)) return
    setBusy(selectedApplication.id)
    setError('')
    setNotice('')
    try {
      const { error: rpcError } = await supabase.rpc('review_organizer_application', {
        p_application_id: selectedApplication.id,
        p_decision: decision,
        p_reason: reason.trim() || null,
        p_internal_notes: internalNotes.trim() || null,
      })
      if (rpcError) throw rpcError
      setNotice(`Application ${decision.replace('_', ' ')} successfully.`)
      setReason('')
      setInternalNotes('')
      await loadApplications()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'The application decision was not completed.')
    } finally {
      setBusy('')
    }
  }

  const reviewVerification = async (decision: 'approved' | 'rejected' | 'changes_requested') => {
    if (!selectedOrganization || busy) return
    if (decision !== 'approved' && !reason.trim()) { setError('A reason is required for this decision.'); return }
    if (!window.confirm(`Confirm ${decision.replace('_', ' ')} verification for ${selectedOrganization.public_name || selectedOrganization.name}?`)) return
    setBusy(selectedOrganization.id)
    setError('')
    setNotice('')
    try {
      const { error: rpcError } = await supabase.rpc('review_organizer_verification', {
        p_organizer_id: selectedOrganization.id,
        p_decision: decision,
        p_note: reason.trim() || null,
      })
      if (rpcError) throw rpcError
      setNotice(`Verification ${decision.replace('_', ' ')} successfully.`)
      setReason('')
      await loadVerifications()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'The verification decision was not completed.')
    } finally {
      setBusy('')
    }
  }

  const manageBadge = async (verified: boolean) => {
    if (!selectedOrganization || busy || !reason.trim()) { if (!reason.trim()) setError('A reason is required to change a verified badge.'); return }
    if (!window.confirm(`${verified ? 'Grant' : 'Revoke'} the verified badge for ${selectedOrganization.public_name || selectedOrganization.name}?`)) return
    setBusy(selectedOrganization.id)
    setError('')
    setNotice('')
    try {
      const { error: rpcError } = await supabase.rpc('manage_organizer_verified_badge', {
        p_organizer_id: selectedOrganization.id,
        p_verified: verified,
        p_reason: reason.trim(),
      })
      if (rpcError) throw rpcError
      setNotice(`Verified badge ${verified ? 'granted' : 'revoked'} successfully.`)
      setReason('')
      await loadVerifications()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'The badge change was not completed.')
    } finally {
      setBusy('')
    }
  }

  const reviewDocument = async (document: OrganizationDocument, status: 'accepted' | 'rejected' | 'changes_requested') => {
    if (busy) return
    if (status !== 'accepted' && !reason.trim()) { setError('A reason is required for this document decision.'); return }
    if (!window.confirm(`Confirm ${status.replace('_', ' ')} for ${document.original_filename || document.document_type}?`)) return
    setBusy(document.id)
    setError('')
    setNotice('')
    try {
      const { error: rpcError } = await supabase.rpc('review_organizer_document', {
        p_document_id: document.id,
        p_status: status,
        p_note: reason.trim() || null,
      })
      if (rpcError) throw rpcError
      setNotice('Document review saved.')
      await loadVerifications()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'The document review was not completed.')
    } finally {
      setBusy('')
    }
  }

  const createSecureLink = async (document: OrganizationDocument) => {
    setBusy(document.id)
    setError('')
    try {
      const { data, error: storageError } = await supabase.storage
        .from('organizer-verification-documents')
        .createSignedUrl(document.storage_path, 60)
      if (storageError) throw storageError
      if (!data?.signedUrl) throw new Error('Storage did not return a signed document URL.')
      setSignedLinks(current => ({ ...current, [document.id]: data.signedUrl }))
    } catch (linkError) {
      setError(linkError instanceof Error ? linkError.message : 'Secure document access could not be created.')
    } finally {
      setBusy('')
    }
  }

  const reviewDeletionRequest = async (request: AccountDeletionRequest, decision: 'in_progress' | 'completed' | 'rejected') => {
    const note = window.prompt('Add a private review note. For completion, record the deletion or lawful anonymization performed.', '')
    if (note === null) return
    if (decision === 'rejected' && !note.trim()) { setError('A reason is required to reject an account deletion request.'); return }
    setBusy(request.id)
    setError('')
    try {
      const { error: rpcError } = await supabase.rpc('admin_review_account_deletion_request', { p_request_id: request.id, p_decision: decision, p_note: note.trim() || null })
      if (rpcError) throw rpcError
      setNotice('Account deletion request updated.')
      await loadRequests()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'The account request was not updated.')
    } finally { setBusy('') }
  }

  const reviewCancellationRequest = async (request: EventCancellationRequest, decision: 'approved' | 'rejected') => {
    const note = window.prompt(`Add a review note for ${request.events?.title || 'this event'}.`, '')
    if (note === null) return
    if (decision === 'rejected' && !note.trim()) { setError('A reason is required to reject an event cancellation request.'); return }
    setBusy(request.id)
    setError('')
    try {
      const { error: rpcError } = await supabase.rpc('admin_review_event_cancellation', { p_request_id: request.id, p_decision: decision, p_note: note.trim() || null })
      if (rpcError) throw rpcError
      setNotice(decision === 'approved' ? 'Event cancellation approved and attendees notified.' : 'Event cancellation request rejected.')
      await loadRequests()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'The cancellation request was not reviewed.')
    } finally { setBusy('') }
  }

  const setOrganizerAccountStatus = async (status: 'approved' | 'suspended') => {
    if (!selectedOrganization || busy) return
    const reviewerReason = reason.trim() || window.prompt(status === 'suspended' ? 'Reason for suspending this organizer' : 'Reason for restoring this organizer', '') || ''
    if (!reviewerReason.trim()) { setError('A reason is required for organizer account status changes.'); return }
    setBusy(selectedOrganization.id)
    setError('')
    try {
      const { error: rpcError } = await supabase.rpc('admin_set_organizer_account_status', { p_organizer_id: selectedOrganization.id, p_status: status, p_reason: reviewerReason.trim() })
      if (rpcError) throw rpcError
      setNotice(status === 'suspended' ? 'Organizer access suspended.' : 'Organizer access restored.')
      setReason('')
      await loadVerifications()
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'Organizer access could not be updated.')
    } finally { setBusy('') }
  }

  if (!isPlatformAdmin) return <p role="alert" className="rounded-xl border p-4 text-sm">Platform administrator access is required.</p>

  const title = view === 'applications' ? 'Organiser applications' : view === 'verification' ? 'Organisation verification' : view === 'requests' ? 'Account and event requests' : 'Audit logs'
  const visibleApplicationReviews = selectedApplication ? applicationReviews.filter(row => row.application_id === selectedApplication.id) : []
  const visibleDocuments = selectedOrganization ? documents.filter(row => row.organizer_id === selectedOrganization.id) : []
  const visibleVerificationReviews = selectedOrganization ? verificationReviews.filter(row => row.organizer_id === selectedOrganization.id) : []

  return <div className="space-y-5">
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div><p className="text-[10px] font-bold uppercase tracking-[.18em]" style={{ color: 'var(--muted-foreground)' }}>Governance workspace</p><h2 className="mt-1 text-xl font-black" style={{ fontFamily: 'Outfit, sans-serif' }}>{title}</h2><p className="mt-1 text-sm" style={{ color: 'var(--muted-foreground)' }}>{view === 'applications' ? 'Review submitted applications and preserve each decision in the application history.' : view === 'verification' ? 'Review secure organisation documents and verification decisions.' : 'Recent administrative actions recorded by the backend.'}</p></div>
      <button type="button" onClick={() => void load()} disabled={loading} className="inline-flex items-center gap-2 rounded-xl border px-3 py-2 text-sm font-semibold disabled:opacity-50" style={{ borderColor: 'var(--border)' }}><RefreshCw size={15} className={loading ? 'animate-spin' : ''} />Refresh</button>
    </div>

    {error && <div role="alert" className="rounded-xl border border-red-500/30 bg-red-500/10 px-4 py-3 text-sm text-red-200"><strong>Request failed.</strong><p className="mt-1 break-words">{error}</p></div>}
    {notice && <div role="status" className="rounded-xl border border-emerald-500/30 bg-emerald-500/10 px-4 py-3 text-sm text-emerald-100">{notice}</div>}
    {view === 'applications' && <p className="rounded-xl border px-4 py-3 text-xs leading-5" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>Decision actions require the permission-checked RPCs in migration 092. If that migration is not deployed, Supabase will reject the action and no success is reported.</p>}
    {view === 'verification' && <p className="rounded-xl border px-4 py-3 text-xs leading-5" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>Private document access depends on migrations 088 and 091. Review, document, badge, and organizer suspension actions require their governance migrations; unavailable backend operations fail closed.</p>}
    {view === 'requests' && <p className="rounded-xl border px-4 py-3 text-xs leading-5" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>These requests contain attendee account-closure and organizer event-cancellation requests. Account closure is completed only after required records are deleted or lawfully anonymized.</p>}
    {view === 'audit' && <p className="rounded-xl border px-4 py-3 text-xs leading-5" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>Audit events require migrations 089 and 091 and are readable only through the database-backed platform administrator policy.</p>}

    {view === 'applications' && <>
      <div className="flex flex-col gap-3 rounded-2xl border p-3 sm:flex-row" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
        <label className="relative min-w-0 flex-1"><Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2" style={{ color: 'var(--muted-foreground)' }} /><input type="search" value={search} onChange={event => setSearch(event.target.value)} placeholder="Search applicant or organisation" aria-label="Search applications" className={`${controlClass} w-full pl-9`} style={controlStyle} /></label>
        <select value={statusFilter} onChange={event => setStatusFilter(event.target.value)} aria-label="Filter by application status" className={controlClass} style={controlStyle}><option value="all">All statuses</option>{(['pending', 'draft', 'changes_requested', 'rejected', 'approved'] as const).map(value => <option key={value} value={value}>{value.replace('_', ' ')}</option>)}</select>
        <select value={typeFilter} onChange={event => setTypeFilter(event.target.value)} aria-label="Filter by organisation type" className={controlClass} style={controlStyle}><option value="all">All organisation types</option>{applicationTypes.map(value => <option key={value} value={value}>{value}</option>)}</select>
      </div>
      {loading && applications.length === 0 ? <p role="status" className="rounded-2xl border p-8 text-center text-sm" style={{ borderColor: 'var(--border)' }}>Loading applications…</p> : filteredApplications.length === 0 ? <p className="rounded-2xl border p-10 text-center text-sm" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{error ? 'Applications could not be loaded.' : applications.length ? 'No applications match these filters.' : 'No organiser applications have been submitted.'}</p> : <div className="grid gap-4 xl:grid-cols-[minmax(0,1.15fr)_minmax(340px,.85fr)]">
        <Panel className="overflow-hidden"><div className="border-b px-4 py-3 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{filteredApplications.length} of {applications.length} applications</div><div className="divide-y" style={{ borderColor: 'var(--border)' }}>{filteredApplications.map(row => <button key={row.id} type="button" onClick={() => { setSelectedId(row.id); setReason(''); setInternalNotes('') }} aria-pressed={selectedId === row.id} className="block w-full p-4 text-left transition-colors" style={{ background: selectedId === row.id ? 'var(--muted)' : 'transparent' }}>
          <div className="flex flex-wrap items-start justify-between gap-3"><div className="min-w-0"><p className="truncate font-bold">{row.public_name}</p><p className="mt-1 truncate text-sm" style={{ color: 'var(--muted-foreground)' }}>{profiles[row.applicant_user_id]?.full_name || row.applicant_name || profiles[row.applicant_user_id]?.email || 'Applicant not identified'}</p><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{row.organization_type} · Submitted <DateText value={row.submitted_at} /></p></div><StatusBadge label={row.status} /></div>
        </button>)}</div></Panel>
        {selectedApplication ? <Panel className="space-y-5 p-5">
          <div className="flex flex-wrap items-start justify-between gap-3"><div><p className="text-[10px] font-bold uppercase tracking-widest" style={{ color: 'var(--muted-foreground)' }}>{selectedApplication.is_reapplication ? 'Reapplication' : 'New application'}</p><h3 className="mt-1 text-lg font-black">{selectedApplication.public_name}</h3></div><StatusBadge label={selectedApplication.status} /></div>
          <div className="grid gap-4 sm:grid-cols-2"><div><h4 className="text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}>Applicant</h4><p className="mt-2 text-sm font-semibold">{selectedApplication.applicant_name || profiles[selectedApplication.applicant_user_id]?.full_name || '—'}</p><p className="mt-1 text-sm">{profiles[selectedApplication.applicant_user_id]?.email || selectedApplication.organization_email || '—'}</p><p className="mt-1 text-sm">{selectedApplication.applicant_position || 'Position not provided'}</p><p className="mt-1 text-sm">{selectedApplication.applicant_phone || profiles[selectedApplication.applicant_user_id]?.phone || 'Phone not provided'}</p></div>
            <div><h4 className="text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}>Organisation</h4><p className="mt-2 text-sm">{selectedApplication.legal_name || 'Legal name not provided'}</p><p className="mt-1 text-sm">{selectedApplication.organization_type} · {selectedApplication.city || 'City not provided'}, {selectedApplication.country || 'Country not provided'}</p><p className="mt-1 text-sm">{selectedApplication.organization_email || 'Email not provided'} · {selectedApplication.organization_phone || 'Phone not provided'}</p><p className="mt-1 text-sm">{selectedApplication.address || 'Address not provided'}</p>{selectedApplication.website && <a className="mt-1 inline-block text-sm underline" style={{ color: 'var(--primary)' }} href={selectedApplication.website} target="_blank" rel="noreferrer">{selectedApplication.website}</a>}</div>
          </div>
          {selectedApplication.description && <div><h4 className="text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}>Description</h4><p className="mt-2 whitespace-pre-wrap text-sm leading-6">{selectedApplication.description}</p></div>}
          <div className="grid gap-3 rounded-xl p-4 text-sm sm:grid-cols-2" style={{ background: 'var(--muted)' }}><p>Declaration: <strong>{selectedApplication.declaration_accepted_at ? 'Accepted' : 'Not accepted'}</strong></p><p>Accepted at: <DateText value={selectedApplication.declaration_accepted_at} /></p><p>Submitted: <DateText value={selectedApplication.submitted_at} /></p><p>Reviewed: <DateText value={selectedApplication.reviewed_at} /></p></div>
          {selectedApplication.social_links && Object.keys(selectedApplication.social_links).length > 0 && <div><h4 className="text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}>Social links</h4><pre className="mt-2 overflow-auto rounded-xl p-3 text-xs" style={{ background: 'var(--muted)' }}>{JSON.stringify(selectedApplication.social_links, null, 2)}</pre></div>}
          {selectedApplication.application_data && Object.keys(selectedApplication.application_data).length > 0 && <div><h4 className="text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}>Additional submitted information</h4><pre className="mt-2 overflow-auto rounded-xl p-3 text-xs" style={{ background: 'var(--muted)' }}>{JSON.stringify(selectedApplication.application_data, null, 2)}</pre></div>}
          {selectedApplication.rejection_reason && <p className="rounded-xl border border-amber-400/20 bg-amber-400/10 p-3 text-sm">Previous reviewer response: {selectedApplication.rejection_reason}</p>}
          <div><h4 className="mb-2 flex items-center gap-2 text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}><History size={14} />Decision history</h4>{visibleApplicationReviews.length ? <div className="space-y-2">{visibleApplicationReviews.map(row => <div key={row.id} className="rounded-xl p-3 text-xs" style={{ background: 'var(--muted)' }}><div className="flex flex-wrap justify-between gap-2"><strong>{row.action.replace('_', ' ')}</strong><DateText value={row.created_at} /></div><p className="mt-1">{row.previous_status || '—'} → {row.new_status}</p>{row.reason && <p className="mt-1">Reason: {row.reason}</p>}{row.internal_notes && <p className="mt-1">Internal note: {row.internal_notes}</p>}</div>)}</div> : <p className="text-sm" style={{ color: 'var(--muted-foreground)' }}>No previous decisions recorded.</p>}</div>
          {selectedApplication.status === 'pending' && <div className="space-y-3 border-t pt-4" style={{ borderColor: 'var(--border)' }}><label className="block text-xs font-semibold">Decision reason <span style={{ color: 'var(--muted-foreground)' }}>(required for rejection or changes)</span><textarea rows={3} value={reason} onChange={event => setReason(event.target.value)} className={`${controlClass} mt-1.5 w-full resize-y`} style={controlStyle} /></label><label className="block text-xs font-semibold">Internal notes<textarea rows={2} value={internalNotes} onChange={event => setInternalNotes(event.target.value)} className={`${controlClass} mt-1.5 w-full resize-y`} style={controlStyle} /></label><div className="flex flex-wrap gap-2"><DecisionButton disabled={busy === selectedApplication.id} tone="approve" onClick={() => void reviewApplication('approved')}>{busy === selectedApplication.id ? 'Saving…' : 'Approve'}</DecisionButton><DecisionButton disabled={busy === selectedApplication.id || !reason.trim()} tone="neutral" onClick={() => void reviewApplication('changes_requested')}>Request changes</DecisionButton><DecisionButton disabled={busy === selectedApplication.id || !reason.trim()} tone="danger" onClick={() => void reviewApplication('rejected')}>Reject</DecisionButton></div></div>}
        </Panel> : <Panel className="flex min-h-64 items-center justify-center p-8 text-center text-sm" style={{ color: 'var(--muted-foreground)' }}>Select an application to inspect its details and decision history.</Panel>}
      </div>}
    </>}

    {view === 'verification' && <>
      <div className="flex flex-col gap-3 rounded-2xl border p-3 sm:flex-row" style={{ background: 'var(--card)', borderColor: 'var(--border)' }}>
        <label className="relative min-w-0 flex-1"><Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2" style={{ color: 'var(--muted-foreground)' }} /><input type="search" value={search} onChange={event => setSearch(event.target.value)} placeholder="Search organisation or applicant" aria-label="Search verification requests" className={`${controlClass} w-full pl-9`} style={controlStyle} /></label>
        <select value={statusFilter} onChange={event => setStatusFilter(event.target.value)} aria-label="Filter by verification status" className={controlClass} style={controlStyle}><option value="pending">Pending review</option><option value="pending_review">Pending review (new)</option><option value="all">All statuses</option><option value="verified">Verified</option><option value="changes_requested">Changes requested</option><option value="rejected">Rejected</option><option value="not_submitted">Not submitted</option><option value="unverified">Unverified</option></select>
        <select value={typeFilter} onChange={event => setTypeFilter(event.target.value)} aria-label="Filter by organisation type" className={controlClass} style={controlStyle}><option value="all">All organisation types</option>{[...new Set(organizations.map(row => row.organization_type).filter((value): value is string => Boolean(value)))].sort().map(value => <option key={value} value={value}>{value}</option>)}</select>
      </div>
      {loading && organizations.length === 0 ? <p role="status" className="rounded-2xl border p-8 text-center text-sm" style={{ borderColor: 'var(--border)' }}>Loading organisations…</p> : filteredOrganizations.length === 0 ? <p className="rounded-2xl border p-10 text-center text-sm" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{error ? 'Verification data could not be loaded.' : organizations.length ? 'No organisations match these filters.' : 'No organisations are available for review.'}</p> : <div className="grid gap-4 xl:grid-cols-[minmax(0,1.15fr)_minmax(340px,.85fr)]">
        <Panel className="overflow-hidden"><div className="border-b px-4 py-3 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--muted-foreground)' }}>{filteredOrganizations.length} organisations</div><div className="divide-y" style={{ borderColor: 'var(--border)' }}>{filteredOrganizations.map(row => <button key={row.id} type="button" onClick={() => { setSelectedId(row.id); setReason(''); setSignedLinks({}) }} aria-pressed={selectedId === row.id} className="block w-full p-4 text-left" style={{ background: selectedId === row.id ? 'var(--muted)' : 'transparent' }}><div className="flex flex-wrap items-start justify-between gap-3"><div className="min-w-0"><p className="truncate font-bold">{row.public_name || row.name}</p><p className="mt-1 truncate text-sm" style={{ color: 'var(--muted-foreground)' }}>{profiles[row.user_id]?.full_name || profiles[row.user_id]?.email || 'Owner not identified'}</p><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{row.organization_type || 'Type not provided'} · Requested <DateText value={row.verification_requested_at} /></p></div><StatusBadge label={row.verification_status || (row.verified ? 'verified' : 'not_submitted')} /></div></button>)}</div></Panel>
        {selectedOrganization ? <Panel className="space-y-5 p-5">
          <div className="flex flex-wrap items-start justify-between gap-3"><div><p className="text-[10px] font-bold uppercase tracking-widest" style={{ color: 'var(--muted-foreground)' }}>Organisation verification</p><h3 className="mt-1 text-lg font-black">{selectedOrganization.public_name || selectedOrganization.name}</h3></div><StatusBadge label={selectedOrganization.verification_status || (selectedOrganization.verified ? 'verified' : 'not_submitted')} /></div>
          <div className="grid gap-3 text-sm sm:grid-cols-2"><p><strong>Legal name:</strong> {selectedOrganization.legal_name || '—'}</p><p><strong>Type:</strong> {selectedOrganization.organization_type || '—'}</p><p><strong>Owner:</strong> {profiles[selectedOrganization.user_id]?.full_name || '—'}</p><p><strong>Email:</strong> {profiles[selectedOrganization.user_id]?.email || '—'}</p><p><strong>Phone:</strong> {selectedOrganization.phone || profiles[selectedOrganization.user_id]?.phone || '—'}</p><p><strong>Location:</strong> {[selectedOrganization.city, selectedOrganization.country].filter(Boolean).join(', ') || '—'}</p><p><strong>Address:</strong> {selectedOrganization.address || '—'}</p><p><strong>Website:</strong> {selectedOrganization.website || '—'}</p><p><strong>Submitted:</strong> <DateText value={selectedOrganization.verification_requested_at} /></p><p><strong>Last reviewed:</strong> <DateText value={selectedOrganization.verification_reviewed_at} /></p></div>
          {selectedOrganization.verification_note && <p className="rounded-xl border border-amber-400/20 bg-amber-400/10 p-3 text-sm">Latest review note: {selectedOrganization.verification_note}</p>}
          <div><h4 className="mb-2 flex items-center gap-2 text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}><FileCheck2 size={14} />Submitted documents</h4>{visibleDocuments.length ? <div className="space-y-3">{visibleDocuments.map(document => <article key={document.id} className="rounded-xl border p-3" style={{ borderColor: 'var(--border)' }}><div className="flex flex-wrap items-start justify-between gap-2"><div><p className="text-sm font-bold">{document.original_filename || document.document_type}</p><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{document.document_type} · {document.mime_type || 'file'} · {document.file_size ? `${Math.round(document.file_size / 1024)} KB` : 'size unavailable'} · Uploaded <DateText value={document.uploaded_at} /></p></div><StatusBadge label={document.status} /></div><div className="mt-3 flex flex-wrap gap-2"><DecisionButton disabled={busy === document.id} tone="neutral" onClick={() => void createSecureLink(document)}>{busy === document.id ? 'Preparing…' : 'Create secure preview link'}</DecisionButton>{signedLinks[document.id] && <a href={signedLinks[document.id]} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 rounded-xl border px-3 py-2 text-xs font-bold" style={{ borderColor: 'var(--border)' }}>Open (expires in 60 sec) <ExternalLink size={13} /></a>}</div>{document.review_notes && <p className="mt-2 text-xs" style={{ color: 'var(--muted-foreground)' }}>Review note: {document.review_notes}</p>}{document.status === 'uploaded' && <div className="mt-3 flex flex-wrap gap-2"><DecisionButton disabled={!!busy} tone="approve" onClick={() => void reviewDocument(document, 'accepted')}>Accept</DecisionButton><DecisionButton disabled={!!busy || !reason.trim()} tone="neutral" onClick={() => void reviewDocument(document, 'changes_requested')}>Request new document</DecisionButton><DecisionButton disabled={!!busy || !reason.trim()} tone="danger" onClick={() => void reviewDocument(document, 'rejected')}>Reject document</DecisionButton></div>}</article>)}</div> : <p className="rounded-xl p-4 text-sm" style={{ background: 'var(--muted)', color: 'var(--muted-foreground)' }}>No verification documents are attached to this organisation.</p>}</div>
          <label className="block text-xs font-semibold">Reviewer reason<textarea rows={3} value={reason} onChange={event => setReason(event.target.value)} placeholder="Required for rejection, changes, or badge changes" className={`${controlClass} mt-1.5 w-full resize-y`} style={controlStyle} /></label>
          <div className="flex flex-wrap items-center gap-2 rounded-xl border p-3" style={{ borderColor: 'var(--border)' }}><span className="mr-auto text-xs">Organizer access: <strong>{selectedOrganization.account_status || 'unknown'}</strong></span>{selectedOrganization.account_status === 'approved' ? <DecisionButton disabled={busy === selectedOrganization.id || !reason.trim()} tone="danger" onClick={() => void setOrganizerAccountStatus('suspended')}>Suspend organizer</DecisionButton> : selectedOrganization.account_status === 'suspended' ? <DecisionButton disabled={busy === selectedOrganization.id || !reason.trim()} tone="approve" onClick={() => void setOrganizerAccountStatus('approved')}>Restore organizer</DecisionButton> : null}</div>
          <div className="flex flex-wrap gap-2">{['pending', 'pending_review'].includes(selectedOrganization.verification_status || '') && <><DecisionButton disabled={busy === selectedOrganization.id} tone="approve" onClick={() => void reviewVerification('approved')}>Approve verification</DecisionButton><DecisionButton disabled={busy === selectedOrganization.id || !reason.trim()} tone="neutral" onClick={() => void reviewVerification('changes_requested')}>Request more documents</DecisionButton><DecisionButton disabled={busy === selectedOrganization.id || !reason.trim()} tone="danger" onClick={() => void reviewVerification('rejected')}>Reject verification</DecisionButton></>}
            {selectedOrganization.verified ? <DecisionButton disabled={busy === selectedOrganization.id || !reason.trim()} tone="danger" onClick={() => void manageBadge(false)}>Revoke verified badge</DecisionButton> : <DecisionButton disabled={busy === selectedOrganization.id || !reason.trim()} tone="neutral" onClick={() => void manageBadge(true)}>Grant verified badge</DecisionButton>}</div>
          <div><h4 className="mb-2 flex items-center gap-2 text-xs font-bold uppercase tracking-wide" style={{ color: 'var(--muted-foreground)' }}><History size={14} />Verification history</h4>{visibleVerificationReviews.length ? <div className="space-y-2">{visibleVerificationReviews.map(row => <div key={row.id} className="rounded-xl p-3 text-xs" style={{ background: 'var(--muted)' }}><div className="flex flex-wrap justify-between gap-2"><strong>{row.action.replace('_', ' ')}</strong><DateText value={row.created_at} /></div><p className="mt-1">{row.previous_status || '—'} → {row.new_status}</p>{row.reason && <p className="mt-1">{row.reason}</p>}</div>)}</div> : <p className="text-sm" style={{ color: 'var(--muted-foreground)' }}>No verification decisions recorded.</p>}</div>
        </Panel> : <Panel className="flex min-h-64 items-center justify-center p-8 text-center text-sm" style={{ color: 'var(--muted-foreground)' }}>Select an organisation to inspect its submitted documents and verification history.</Panel>}
      </div>}
    </>}

    {view === 'requests' && <div className="grid gap-5 xl:grid-cols-2">
      <Panel className="overflow-hidden"><div className="border-b p-4" style={{ borderColor: 'var(--border)' }}><h3 className="font-bold">Account deletion requests</h3><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>Complete only after applying the retention review and recording deletion or anonymization.</p></div>
        {loading && deletionRequests.length === 0 ? <p role="status" className="p-6 text-sm">Loading requests…</p> : deletionRequests.length ? <div className="divide-y" style={{ borderColor: 'var(--border)' }}>{deletionRequests.map(request => <article key={request.id} className="space-y-3 p-4"><div className="flex flex-wrap justify-between gap-2"><div><p className="font-semibold">{request.requester_email}</p><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>Submitted <DateText value={request.created_at} /></p></div><StatusBadge label={request.status} /></div>{request.reason && <p className="text-sm">{request.reason}</p>}{request.review_note && <p className="text-xs" style={{ color: 'var(--muted-foreground)' }}>Review note: {request.review_note}</p>}{['pending', 'in_progress'].includes(request.status) && <div className="flex flex-wrap gap-2"><DecisionButton disabled={!!busy} tone="neutral" onClick={() => void reviewDeletionRequest(request, 'in_progress')}>Start review</DecisionButton><DecisionButton disabled={!!busy} tone="approve" onClick={() => void reviewDeletionRequest(request, 'completed')}>Mark complete</DecisionButton><DecisionButton disabled={!!busy} tone="danger" onClick={() => void reviewDeletionRequest(request, 'rejected')}>Reject</DecisionButton></div>}</article>)}</div> : <p className="p-6 text-sm" style={{ color: 'var(--muted-foreground)' }}>No account deletion requests.</p>}
      </Panel>
      <Panel className="overflow-hidden"><div className="border-b p-4" style={{ borderColor: 'var(--border)' }}><h3 className="font-bold">Event cancellation requests</h3><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>Approving cancels the event and notifies attendees with confirmed orders.</p></div>
        {loading && cancellationRequests.length === 0 ? <p role="status" className="p-6 text-sm">Loading requests…</p> : cancellationRequests.length ? <div className="divide-y" style={{ borderColor: 'var(--border)' }}>{cancellationRequests.map(request => <article key={request.id} className="space-y-3 p-4"><div className="flex flex-wrap justify-between gap-2"><div><p className="font-semibold">{request.events?.title || 'Event'}</p><p className="mt-1 text-xs" style={{ color: 'var(--muted-foreground)' }}>{request.organizers?.name || 'Organizer'} · Submitted <DateText value={request.created_at} /></p></div><StatusBadge label={request.status} /></div><p className="text-sm">{request.reason}</p>{request.status === 'pending' && <div className="flex flex-wrap gap-2"><DecisionButton disabled={!!busy} tone="approve" onClick={() => void reviewCancellationRequest(request, 'approved')}>Approve cancellation</DecisionButton><DecisionButton disabled={!!busy} tone="danger" onClick={() => void reviewCancellationRequest(request, 'rejected')}>Reject</DecisionButton></div>}</article>)}</div> : <p className="p-6 text-sm" style={{ color: 'var(--muted-foreground)' }}>No event cancellation requests.</p>}
      </Panel>
    </div>}

    {view === 'audit' && <Panel className="overflow-hidden">
      {loading && auditRows.length === 0 ? <p role="status" className="p-8 text-center text-sm">Loading audit events…</p> : auditRows.length === 0 ? <p className="p-10 text-center text-sm" style={{ color: 'var(--muted-foreground)' }}>{error ? 'Audit events could not be loaded.' : 'No administrative audit events have been recorded.'}</p> : <div className="overflow-x-auto"><table className="w-full min-w-[860px] text-left text-sm"><thead><tr style={{ background: 'var(--muted)' }}>{['Action', 'Entity', 'Actor', 'Date', 'Metadata'].map(value => <th key={value} className="px-4 py-3 text-[10px] font-bold uppercase tracking-widest" style={{ color: 'var(--muted-foreground)' }}>{value}</th>)}</tr></thead><tbody>{auditRows.map(row => <tr key={row.id} className="border-t align-top" style={{ borderColor: 'var(--border)' }}><td className="px-4 py-3 font-semibold">{row.action.replace(/_/g, ' ')}</td><td className="px-4 py-3">{row.entity_type}<span className="mt-1 block max-w-48 truncate font-mono text-[10px]" style={{ color: 'var(--muted-foreground)' }}>{row.entity_id || '—'}</span></td><td className="px-4 py-3">{profiles[row.actor_user_id || '']?.full_name || profiles[row.actor_user_id || '']?.email || 'System / removed user'}</td><td className="whitespace-nowrap px-4 py-3 text-xs"><DateText value={row.created_at} /></td><td className="max-w-sm px-4 py-3"><pre className="whitespace-pre-wrap break-words text-[11px]">{JSON.stringify(row.metadata || {})}</pre></td></tr>)}</tbody></table></div>}
    </Panel>}
  </div>
}
