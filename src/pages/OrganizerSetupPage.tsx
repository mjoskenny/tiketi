import { useEffect, useState, type DragEvent, type ReactNode } from 'react'
import { ArrowRight, CalendarDays, ClipboardList, Clock3, FileCheck2, ImagePlus, LayoutDashboard, Plus, RefreshCw, Settings, Sparkles, Upload, UsersRound, X } from 'lucide-react'
import { QPassaMark } from '../components/QPassaMark'
import OrganizerDashboardNav from '../components/OrganizerDashboardNav'
import { useAuth } from '../context/AuthContext'
import { signOut, supabase } from '../lib/supabase'
import { EVENT_CATEGORIES } from '../lib/eventCategories'

type Props = { navigate: (page: string) => void }
type ApplicationStatus = 'draft' | 'pending' | 'approved' | 'rejected' | 'changes_requested'
type UploadAsset = { name: string; path: string; url?: string; size: number; mimeType: string }
type SocialLink = { id: string; platform: string; url: string }
type OrganizationSetupData = {
  category: string
  currency: string
  tax_registration_number: string
  regulatory_compliance: 'yes' | 'no' | ''
  registration_certificate: UploadAsset | null
  organization_logo: UploadAsset | null
  background_image: UploadAsset | null
  supporting_images: UploadAsset[]
  organization_video_url: string
  visibility: 'public' | 'private'
}
type Application = {
  id: string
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
  logo_url: string | null
  website: string | null
  social_links: Record<string, string> | null
  applicant_name: string | null
  applicant_position: string | null
  applicant_phone: string | null
  declaration_accepted_at: string | null
  application_data: Record<string, unknown> | null
  status: ApplicationStatus
  rejection_reason: string | null
}
type SetupForm = {
  organizationType: string
  publicName: string
  legalName: string
  category: string
  currency: string
  taxRegistrationNumber: string
  regulatoryCompliance: 'yes' | 'no' | ''
  registrationCertificate: UploadAsset | null
  organizationLogo: UploadAsset | null
  backgroundImage: UploadAsset | null
  supportingImages: UploadAsset[]
  videoUrl: string
  visibility: 'public' | 'private'
  description: string
  organizationEmail: string
  organizationPhone: string
  country: string
  city: string
  address: string
  website: string
  socialLinks: SocialLink[]
  applicantName: string
  applicantPosition: string
  applicantPhone: string
  declaration: boolean
}

const MAX_FILE_SIZE = 5 * 1024 * 1024
const IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/gif']
const COUNTRIES = [
  'Algeria', 'Angola', 'Benin', 'Botswana', 'Burkina Faso', 'Burundi', 'Cabo Verde', 'Cameroon',
  'Central African Republic', 'Chad', 'Comoros', 'Congo', 'Côte d’Ivoire', 'Democratic Republic of the Congo',
  'Djibouti', 'Egypt', 'Equatorial Guinea', 'Eritrea', 'Eswatini', 'Ethiopia', 'Gabon', 'Gambia', 'Ghana',
  'Guinea', 'Guinea-Bissau', 'Kenya', 'Lesotho', 'Liberia', 'Libya', 'Madagascar', 'Malawi', 'Mali',
  'Mauritania', 'Mauritius', 'Morocco', 'Mozambique', 'Namibia', 'Niger', 'Nigeria', 'Rwanda',
  'São Tomé and Príncipe', 'Senegal', 'Seychelles', 'Sierra Leone', 'Somalia', 'South Africa',
  'South Sudan', 'Sudan', 'Tanzania', 'Togo', 'Tunisia', 'Uganda', 'Zambia', 'Zimbabwe',
  'France', 'United Arab Emirates', 'United Kingdom', 'United States', 'Other',
]
const CURRENCIES = [
  ['BIF', 'Burundian Franc'], ['CDF', 'Congolese Franc'], ['EUR', 'Euro'], ['GHS', 'Ghanaian Cedi'],
  ['KES', 'Kenyan Shilling'], ['NGN', 'Nigerian Naira'], ['RWF', 'Rwandan Franc'], ['TZS', 'Tanzanian Shilling'],
  ['UGX', 'Ugandan Shilling'], ['USD', 'US Dollar'], ['XAF', 'Central African CFA Franc'],
  ['XOF', 'West African CFA Franc'], ['ZAR', 'South African Rand'],
] as const
const SOCIAL_PLATFORMS = ['Instagram', 'Facebook', 'TikTok', 'YouTube', 'X', 'LinkedIn', 'Other']

const emptyForm = (profileName = '', profileEmail = '', profilePhone = ''): SetupForm => ({
  organizationType: 'company',
  publicName: '',
  legalName: '',
  category: '',
  currency: '',
  taxRegistrationNumber: '',
  regulatoryCompliance: '',
  registrationCertificate: null,
  organizationLogo: null,
  backgroundImage: null,
  supportingImages: [],
  videoUrl: '',
  visibility: 'public',
  description: '',
  organizationEmail: profileEmail,
  organizationPhone: profilePhone,
  country: '',
  city: '',
  address: '',
  website: '',
  socialLinks: [],
  applicantName: profileName || profileEmail.split('@')[0] || '',
  applicantPosition: '',
  applicantPhone: profilePhone,
  declaration: false,
})

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

function assetFrom(value: unknown): UploadAsset | null {
  if (!isRecord(value) || typeof value.name !== 'string' || typeof value.path !== 'string') return null
  return {
    name: value.name,
    path: value.path,
    url: typeof value.url === 'string' ? value.url : undefined,
    size: typeof value.size === 'number' ? value.size : 0,
    mimeType: typeof value.mimeType === 'string' ? value.mimeType : '',
  }
}

function videoProviderUrl(value: string) {
  if (!value.trim()) return true
  try {
    const host = new URL(value).hostname.toLowerCase().replace(/^www\./, '')
    return ['youtube.com', 'youtu.be', 'vimeo.com', 'dailymotion.com'].some(domain => host === domain || host.endsWith(`.${domain}`))
  } catch {
    return false
  }
}

function formatFileSize(size: number) {
  return size < 1024 * 1024 ? `${Math.max(1, Math.round(size / 1024))} KB` : `${(size / (1024 * 1024)).toFixed(1)} MB`
}

function Field({ label, optional = false, hint, group = false, children }: { label: string; optional?: boolean; hint?: string; group?: boolean; children: ReactNode }) {
  const Wrapper = group ? 'div' : 'label'
  return <Wrapper className="organizer-setup-label">
    <span className="organizer-setup-label-title">{label}{optional ? <small>Optional</small> : <i aria-hidden="true">*</i>}</span>
    {hint && <span className="organizer-setup-hint">{hint}</span>}
    {children}
  </Wrapper>
}

function Section({ title, description, number, children }: { title: string; description?: string; number: string; children: ReactNode }) {
  return <section className="organizer-setup-section">
    <header className="organizer-setup-section-heading"><span>{number}</span><div><h2>{title}</h2>{description && <p>{description}</p>}</div></header>
    {children}
  </section>
}

export default function OrganizerSetupPage({ navigate }: Props) {
  const { user, profile, organizer, organizerOptions, switchOrganizer, teamMembership, refreshProfile } = useAuth()
  const [application, setApplication] = useState<Application | null>(null)
  const [form, setForm] = useState<SetupForm>(() => emptyForm(profile?.full_name ?? '', profile?.email ?? user?.email ?? '', profile?.phone ?? ''))
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [uploading, setUploading] = useState<string[]>([])
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')
  const [sidebarOpen, setSidebarOpen] = useState(() => window.innerWidth >= 768)
  const [theme, setTheme] = useState<'dark' | 'light'>(() => document.documentElement.dataset.theme === 'light' ? 'light' : 'dark')

  const toggleTheme = () => {
    const next = theme === 'dark' ? 'light' : 'dark'
    document.documentElement.dataset.theme = next
    window.localStorage.setItem('qpassa-theme', next)
    setTheme(next)
  }
  const dashboardNavItems = [
    { key: 'overview', label: 'Overview' },
    { key: 'events', label: 'Events' },
    { key: 'orders', label: 'Reservations' },
    { key: 'customers', label: 'Attendees' },
    { key: 'settings', label: 'Settings' },
  ]
  const dashboardNavIcons = { overview: LayoutDashboard, events: CalendarDays, orders: ClipboardList, customers: UsersRound, settings: Settings }
  const dashboardSectionPaths = { overview: '/dashboard/overview', events: '/dashboard/events', orders: '/dashboard/orders', customers: '/dashboard/customers', settings: '/dashboard/settings' }
  const dashboardNavGroups = [{ label: 'Dashboard', keys: dashboardNavItems.map(item => item.key) }]
  const openDashboardPath = (path: string) => {
    navigate('dashboard')
    if (window.location.pathname !== path) window.history.pushState({}, '', path)
    window.dispatchEvent(new PopStateEvent('popstate'))
  }

  useEffect(() => {
    if (!user) return
    void (async () => {
      setLoading(true)
      const { data, error: loadError } = await supabase
        .from('organizer_applications')
        .select('*')
        .eq('applicant_user_id', user.id)
        .order('updated_at', { ascending: false })
        .limit(1)
        .maybeSingle()
      if (loadError) setError(loadError.message)
      if (data) {
        const row = data as unknown as Application
        const metadata = row.application_data ?? {}
        const saved = isRecord(metadata.organization_setup) ? metadata.organization_setup : {}
        const savedLogo = assetFrom(saved.organization_logo)
        const logo = savedLogo || (row.logo_url ? { name: 'Current organization logo', path: '', url: row.logo_url, size: 0, mimeType: '' } : null)
        const savedSocials = Object.entries(row.social_links ?? {}).map(([platform, url], index) => ({ id: `saved-${index}`, platform, url }))
        const savedImages = Array.isArray(saved.supporting_images) ? saved.supporting_images.map(assetFrom).filter((asset): asset is UploadAsset => Boolean(asset)) : []
        const compliance = saved.regulatory_compliance === 'yes' || saved.regulatory_compliance === 'no' ? saved.regulatory_compliance : ''
        setApplication(row)
        setForm({
          ...emptyForm(profile?.full_name ?? '', profile?.email ?? user.email ?? '', profile?.phone ?? ''),
          organizationType: row.organization_type || 'company',
          publicName: row.public_name || '',
          legalName: row.legal_name || '',
          category: typeof saved.category === 'string' ? saved.category : '',
          currency: typeof saved.currency === 'string' ? saved.currency : '',
          taxRegistrationNumber: typeof saved.tax_registration_number === 'string' ? saved.tax_registration_number : '',
          regulatoryCompliance: compliance,
          registrationCertificate: assetFrom(saved.registration_certificate),
          organizationLogo: logo,
          backgroundImage: assetFrom(saved.background_image),
          supportingImages: savedImages.slice(0, 5),
          videoUrl: typeof saved.organization_video_url === 'string' ? saved.organization_video_url : '',
          visibility: saved.visibility === 'private' ? 'private' : 'public',
          description: row.description || '',
          organizationEmail: row.organization_email || profile?.email || user.email || '',
          organizationPhone: row.organization_phone || profile?.phone || '',
          country: row.country || '',
          city: row.city || '',
          address: row.address || '',
          website: row.website || '',
          socialLinks: savedSocials,
          applicantName: row.applicant_name || profile?.full_name || user.email?.split('@')[0] || '',
          applicantPosition: row.applicant_position || '',
          applicantPhone: row.applicant_phone || profile?.phone || '',
          declaration: Boolean(row.declaration_accepted_at),
        })
      } else if (!loadError && organizer && organizer.user_id === user.id) {
        const current = organizer as typeof organizer & Record<string, unknown>
        const existingImages = Array.isArray(current.supporting_images) ? current.supporting_images.map(assetFrom).filter((asset): asset is UploadAsset => Boolean(asset)) : []
        const existingSocials = isRecord(current.social_links)
          ? Object.entries(current.social_links).map(([platform, url], index) => ({ id: `organizer-${index}`, platform, url: String(url) }))
          : []
        setForm({
          ...emptyForm(profile?.full_name ?? '', profile?.email ?? user.email ?? '', profile?.phone ?? ''),
          organizationType: typeof current.organization_type === 'string' ? current.organization_type : 'company',
          publicName: typeof current.public_name === 'string' ? current.public_name : organizer.name,
          legalName: typeof current.legal_name === 'string' ? current.legal_name : '',
          category: typeof current.category === 'string' ? current.category : '',
          currency: typeof current.currency === 'string' ? current.currency : '',
          organizationLogo: organizer.logo_url ? { name: 'Current organization logo', path: '', url: organizer.logo_url, size: 0, mimeType: '' } : null,
          backgroundImage: typeof current.background_image_url === 'string' ? { name: 'Current background image', path: '', url: current.background_image_url, size: 0, mimeType: '' } : null,
          supportingImages: existingImages.slice(0, 5),
          videoUrl: typeof current.organization_video_url === 'string' ? current.organization_video_url : '',
          visibility: current.visibility === 'private' ? 'private' : 'public',
          description: organizer.description || '',
          organizationEmail: typeof current.organization_email === 'string' ? current.organization_email : profile?.email || user.email || '',
          organizationPhone: organizer.phone || profile?.phone || '',
          country: typeof current.country === 'string' ? current.country : '',
          city: organizer.city || '',
          address: typeof current.address === 'string' ? current.address : '',
          website: organizer.website || '',
          socialLinks: existingSocials,
        })
      }
      setLoading(false)
    })()
  }, [user?.id, organizer?.id])

  const payload = () => ({
    applicant_user_id: user!.id,
    organizer_id: application?.organizer_id ?? (organizer?.user_id === user?.id ? organizer?.id ?? null : null),
    is_reapplication: Boolean(application?.is_reapplication || application?.organizer_id || (organizer?.user_id === user?.id ? organizer?.id : null)),
    organization_type: form.organizationType,
    public_name: form.publicName.trim(),
    legal_name: form.legalName.trim() || null,
    description: form.description.trim() || null,
    organization_email: form.organizationEmail.trim() || null,
    organization_phone: form.organizationPhone.trim() || null,
    country: form.country.trim() || null,
    city: form.city.trim() || null,
    address: form.address.trim() || null,
    website: form.website.trim() || null,
    logo_url: form.organizationLogo?.url ?? null,
    social_links: Object.fromEntries(form.socialLinks.filter(link => link.url.trim()).map(link => [link.platform, link.url.trim()])),
    applicant_name: form.applicantName.trim() || profile?.full_name || user?.email?.split('@')[0] || null,
    applicant_position: form.applicantPosition.trim() || null,
    applicant_phone: form.applicantPhone.trim() || null,
    declaration_accepted_at: form.declaration ? new Date().toISOString() : null,
    application_data: {
      ...(application?.application_data ?? {}),
      organization_setup: {
        category: form.category,
        currency: form.currency,
        tax_registration_number: form.taxRegistrationNumber.trim(),
        regulatory_compliance: form.regulatoryCompliance,
        registration_certificate: form.registrationCertificate,
        organization_logo: form.organizationLogo,
        background_image: form.backgroundImage,
        supporting_images: form.supportingImages,
        organization_video_url: form.videoUrl.trim(),
        visibility: form.visibility,
      } satisfies OrganizationSetupData,
    },
  })

  const validate = (submit: boolean) => {
    if (!form.publicName.trim()) return 'Enter the organization name.'
    if (!form.organizationType) return 'Choose an organization type.'
    if (submit) {
      if (!form.category) return 'Choose an organization category.'
      if (!form.country) return 'Choose a country.'
      if (!form.currency) return 'Choose a currency.'
      if (!form.regulatoryCompliance) return 'Tell us whether your business complies with relevant regulations.'
      if (!form.organizationLogo?.url) return 'Upload an organization logo.'
      if (!form.backgroundImage?.url) return 'Upload a background image.'
      if (!form.organizationEmail.trim() || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(form.organizationEmail.trim())) return 'Enter a valid organization email address.'
      if (!form.declaration) return 'Agree to the Organiser Agreement and Data Processing Addendum before submitting.'
    }
    if (form.website.trim() && !/^https?:\/\//i.test(form.website.trim())) return 'Add the full website address, beginning with https://.'
    if (!videoProviderUrl(form.videoUrl)) return 'Use a valid YouTube, Vimeo, or Dailymotion link for the organization video.'
    if (form.supportingImages.length > 5) return 'You can upload up to five supporting images.'
    return ''
  }

  const saveDraft = async (submit = false) => {
    if (!user) { navigate('auth-organizer'); return null }
    const validationError = validate(submit)
    if (validationError) { setError(validationError); return null }
    if (uploading.length) { setError('Wait for your files to finish uploading.'); return null }

    setSaving(true)
    setError('')
    setMessage('')

    let saved = application
    const values = payload()
    if (application?.status === 'pending') {
      setError('This application is already awaiting review.')
      setSaving(false)
      return null
    }

    if (saved && saved.status !== 'approved') {
      const { data, error: updateError } = await supabase
        .from('organizer_applications')
        .update(values)
        .eq('id', saved.id)
        .select('*')
        .single()
      if (updateError) { setError(updateError.message); setSaving(false); return null }
      saved = data as unknown as Application
    } else {
      const { data, error: insertError } = await supabase
        .from('organizer_applications')
        .insert({
          ...values,
          organizer_id: saved?.organizer_id ?? (organizer?.user_id === user.id ? organizer.id : null),
          status: 'draft',
          is_reapplication: Boolean(saved?.is_reapplication || saved?.organizer_id || (organizer?.user_id === user.id ? organizer.id : null)),
        })
        .select('*')
        .single()
      if (insertError) { setError(insertError.message); setSaving(false); return null }
      saved = data as unknown as Application
    }

    setApplication(saved)
    if (!submit) {
      setMessage('Draft saved.')
      setSaving(false)
      return saved
    }

    const { data: submitted, error: submitError } = await supabase.rpc('submit_organizer_application', { p_application_id: saved.id })
    if (submitError) { setError(submitError.message); setSaving(false); return null }

    setApplication(submitted as unknown as Application)
    await refreshProfile()
    setSaving(false)
    setMessage('Application submitted. We will notify you when it is reviewed.')
    return submitted
  }

  async function storeUpload(file: File, privateDocument = false) {
    if (file.size > MAX_FILE_SIZE) throw new Error(`${file.name} is larger than the 5 MB limit.`)
    if (privateDocument ? !['application/pdf', 'image/jpeg', 'image/png'].includes(file.type) : !IMAGE_TYPES.includes(file.type)) {
      throw new Error(privateDocument ? 'Use a PDF, JPG, or PNG certificate.' : 'Use a JPG, PNG, WEBP, or GIF image.')
    }
    const safeName = file.name.replace(/[^\w.-]+/g, '-').slice(-100) || 'upload'
    const randomId = typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID() : `${Date.now()}-${Math.random().toString(36).slice(2)}`
    const path = `${user!.id}/applications/${randomId}-${safeName}`
    const bucket = privateDocument ? 'organizer-verification-documents' : 'organizer-application-media'
    const { error: uploadError } = await supabase.storage.from(bucket).upload(path, file, {
      cacheControl: '3600',
      contentType: file.type,
      upsert: false,
    })
    if (uploadError) throw new Error(uploadError.message)
    const url = privateDocument ? undefined : supabase.storage.from(bucket).getPublicUrl(path).data.publicUrl
    return { name: file.name, path, url, size: file.size, mimeType: file.type } satisfies UploadAsset
  }

  async function removeUpload(asset: UploadAsset | null, privateDocument = false) {
    if (!asset?.path) return
    const { error: removeError } = await supabase.storage
      .from(privateDocument ? 'organizer-verification-documents' : 'organizer-application-media')
      .remove([asset.path])
    if (removeError) setError(`The form was updated, but ${asset.name} could not be removed from storage.`)
  }

  async function uploadOne(file: File, slot: 'logo' | 'background' | 'certificate') {
    setError('')
    setUploading(current => [...current, slot])
    try {
      const asset = await storeUpload(file, slot === 'certificate')
      const previous = slot === 'logo' ? form.organizationLogo : slot === 'background' ? form.backgroundImage : form.registrationCertificate
      setForm(current => ({
        ...current,
        ...(slot === 'logo' ? { organizationLogo: asset } : {}),
        ...(slot === 'background' ? { backgroundImage: asset } : {}),
        ...(slot === 'certificate' ? { registrationCertificate: asset } : {}),
      }))
      if (previous?.path) void removeUpload(previous, slot === 'certificate')
      setMessage('File uploaded. Save your draft to keep it with the application.')
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'The file could not be uploaded.')
    } finally {
      setUploading(current => current.filter(item => item !== slot))
    }
  }

  async function uploadSupporting(files: FileList | File[]) {
    const selected = Array.from(files)
    const remaining = Math.max(0, 5 - form.supportingImages.length)
    if (!remaining) { setError('You can upload up to five supporting images.'); return }
    if (selected.length > remaining) setError(`Only ${remaining} more supporting ${remaining === 1 ? 'image is' : 'images are'} allowed.`)
    setUploading(current => [...current, 'supporting'])
    for (const file of selected.slice(0, remaining)) {
      try {
        const asset = await storeUpload(file)
        setForm(current => current.supportingImages.length >= 5 ? current : ({ ...current, supportingImages: [...current.supportingImages, asset] }))
      } catch (reason) {
        setError(reason instanceof Error ? reason.message : `${file.name} could not be uploaded.`)
      }
    }
    setUploading(current => current.filter(item => item !== 'supporting'))
  }

  const handleSupportingDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault()
    if (event.dataTransfer.files.length) void uploadSupporting(event.dataTransfer.files)
  }

  const addSocialLink = () => setForm(current => ({ ...current, socialLinks: [...current.socialLinks, { id: `${Date.now()}-${Math.random()}`, platform: 'Instagram', url: '' }] }))
  const updateSocialLink = (id: string, field: 'platform' | 'url', value: string) => setForm(current => ({ ...current, socialLinks: current.socialLinks.map(link => link.id === id ? { ...link, [field]: value } : link) }))

  if (!user) {
    return <main className="organizer-setup-page"><div className="organizer-setup-shell"><button type="button" className="organizer-setup-brand" onClick={() => navigate('dashboard')} aria-label="Back to organizer dashboard"><QPassaMark className="organizer-setup-brand-mark" /><span>QPassa</span></button><section className="organizer-setup-intro"><h1>Sign in to start your organization setup.</h1><p>Your official organization application is available after signing in to your QPassa account.</p><div className="organizer-setup-actions mt-6"><button type="button" onClick={() => navigate('auth-organizer')}>Sign in to continue</button></div></section></div></main>
  }

  const pending = application?.status === 'pending'
  const needsChanges = application?.status === 'changes_requested' || application?.status === 'rejected'
  return (
    <div className="organizer-dashboard-shell flex min-h-screen" style={{ background: 'var(--background)', color: 'var(--foreground)' }}>
      <OrganizerDashboardNav
        isOpen={sidebarOpen}
        onToggle={() => setSidebarOpen(value => !value)}
        currentSection="settings"
        navItems={dashboardNavItems}
        navGroups={dashboardNavGroups}
        navIcons={dashboardNavIcons}
        sectionPaths={dashboardSectionPaths}
        onSelectSection={section => openDashboardPath(dashboardSectionPaths[section as keyof typeof dashboardSectionPaths] ?? '/dashboard/overview')}
        organizationName={organizer?.name || form.publicName || 'Organization setup'}
        organizationLogoUrl={organizer?.logo_url ?? null}
        organizationRole={organizer && organizer.user_id !== profile?.id ? teamMembership?.organizer_roles?.name ?? 'Team member' : 'Owner'}
        organizerOptions={organizerOptions}
        activeOrganizerId={organizer?.id ?? ''}
        onSwitchOrganizer={switchOrganizer}
        fullName={profile?.full_name?.trim() || organizer?.name || 'QPassa user'}
        email={profile?.email || user.email || ''}
        avatarUrl={profile?.profile_image || profile?.avatar_url || null}
        theme={theme}
        onToggleTheme={toggleTheme}
        searchValue=""
        onSearchChange={() => {}}
        onSearch={() => {}}
        canCreateEvent={Boolean(organizer)}
        onCreateEvent={() => openDashboardPath('/dashboard/events/new')}
        notifications={[]}
        onOpenNotification={() => {}}
        onViewNotifications={() => openDashboardPath('/dashboard/overview')}
        onOpenSettings={() => openDashboardPath('/dashboard/settings')}
        onSignOut={() => { void signOut() }}
      />
      <div className={`organizer-dashboard-main flex min-w-0 flex-1 flex-col ${sidebarOpen ? 'organizer-sidebar-is-open' : ''}`}>
        <main className="flex-1 min-w-0 flex flex-col">
          <div className="flex-1 overflow-auto px-4 pb-4 pt-3">
      <section className="organizer-setup-page">
      <div className="organizer-setup-shell">
        <div className="organizer-setup-content">
          <div className="organizer-setup-intro">
            <h1>{pending ? 'Your application is under review.' : needsChanges ? 'Update and resubmit.' : organizer?.user_id === user.id ? 'Complete your organization profile.' : 'Create Organization'}</h1>
            <p>{pending ? 'A platform reviewer is checking the information you submitted. Organizer access is enabled only after approval.' : organizer?.user_id === user.id ? 'Update your organization profile and submit the changes for review.' : 'Give your organization a name and add basic info.'}</p>
            {pending && <div className="organizer-setup-status"><Clock3 size={17} /><div><strong>Submission pending</strong><small>Submitted applications cannot be edited while review is in progress.</small></div></div>}
            {needsChanges && <div className="organizer-setup-status organizer-setup-status-warning"><RefreshCw size={17} /><div><strong>{application?.status === 'changes_requested' ? 'Changes requested' : 'Application rejected'}</strong><small>{application?.rejection_reason || 'Review the details, make corrections, and submit again.'}</small></div></div>}
          </div>

          <form className="organizer-setup-form" onSubmit={event => { event.preventDefault(); void saveDraft(true) }}>
            {error && <p className="organizer-setup-error" role="alert">{error}</p>}
            {message && <p className="organizer-setup-success" role="status">{message}</p>}

            {loading ? <p className="organizer-setup-note" role="status">Loading your application…</p> : pending ? (
              <p className="organizer-setup-note">Your submitted details are locked until the reviewer completes the review.</p>
            ) : (
              <>
                <Section number="01" title="Organization Details">
                  <div className="organizer-setup-field-row">
                    <Field label="Organization Name"><input required value={form.publicName} onChange={event => setForm(current => ({ ...current, publicName: event.target.value }))} placeholder="Enter Organization Name" /></Field>
                    <Field label="Category"><select required value={form.category} onChange={event => setForm(current => ({ ...current, category: event.target.value }))}><option value="">Select category</option>{EVENT_CATEGORIES.map(category => <option key={category} value={category}>{category}</option>)}</select></Field>
                  </div>
                  <div className="organizer-setup-field-row">
                    <Field label="Country"><select required value={form.country} onChange={event => setForm(current => ({ ...current, country: event.target.value }))}><option value="">Select Country</option>{!COUNTRIES.includes(form.country) && form.country && <option value={form.country}>{form.country}</option>}{COUNTRIES.map(country => <option key={country} value={country}>{country}</option>)}</select></Field>
                    <Field label="Currency"><select required value={form.currency} onChange={event => setForm(current => ({ ...current, currency: event.target.value }))}><option value="">Select Currency</option>{CURRENCIES.map(([code, name]) => <option key={code} value={code}>{code} — {name}</option>)}</select></Field>
                  </div>
                  <div className="organizer-setup-field-row">
                    <Field label="City" optional><input value={form.city} onChange={event => setForm(current => ({ ...current, city: event.target.value }))} placeholder="Your town or city" /></Field>
                    <Field label="Tax Registration Number" optional><input value={form.taxRegistrationNumber} onChange={event => setForm(current => ({ ...current, taxRegistrationNumber: event.target.value }))} placeholder="Enter Registration Number" /></Field>
                  </div>
                  <div className="organizer-setup-field-row">
                    <Field label="Organization Website" optional><input type="url" value={form.website} onChange={event => setForm(current => ({ ...current, website: event.target.value }))} placeholder="https://example.com" /></Field>
                    <Field label="Legal Organization Type" optional><select value={form.organizationType} onChange={event => setForm(current => ({ ...current, organizationType: event.target.value }))}><option value="company">Company</option><option value="association">Association</option><option value="venue">Venue</option><option value="individual">Individual / creator</option><option value="other">Other</option></select></Field>
                  </div>
                  <Field label="Legal Name" optional><input value={form.legalName} onChange={event => setForm(current => ({ ...current, legalName: event.target.value }))} placeholder="Registered entity name" /></Field>
                  <Field label="Business address" optional><input value={form.address} onChange={event => setForm(current => ({ ...current, address: event.target.value }))} placeholder="Street, neighborhood or district" /></Field>
                  <fieldset className="organizer-setup-compliance">
                    <legend>Is Your Business Compliant With Relevant Regulatory Requirements? <i aria-hidden="true">*</i></legend>
                    <div className="organizer-setup-choice-row">
                      {(['yes', 'no'] as const).map(answer => <label className={`organizer-setup-choice${form.regulatoryCompliance === answer ? ' is-selected' : ''}`} key={answer}><input required type="radio" name="regulatory-compliance" value={answer} checked={form.regulatoryCompliance === answer} onChange={() => setForm(current => ({ ...current, regulatoryCompliance: answer }))} /><span>{answer === 'yes' ? 'Yes' : 'No'}</span></label>)}
                    </div>
                  </fieldset>
                  <Field label="Business Registration Certificate" optional group hint="PDF, JPG, or PNG. Max 5 MB.">
                    <div className="organizer-file-row"><label className="organizer-file-button"><input type="file" accept="application/pdf,image/jpeg,image/png" onChange={event => { const file = event.currentTarget.files?.[0]; event.currentTarget.value = ''; if (file) void uploadOne(file, 'certificate') }} /><FileCheck2 size={17} />{uploading.includes('certificate') ? 'Uploading…' : 'Choose File'}</label><span>{form.registrationCertificate ? `${form.registrationCertificate.name} · ${formatFileSize(form.registrationCertificate.size)}` : 'No file selected'}</span>{form.registrationCertificate && <button type="button" className="organizer-setup-remove-file" aria-label="Remove registration certificate" onClick={() => { const current = form.registrationCertificate; setForm(value => ({ ...value, registrationCertificate: null })); void removeUpload(current, true) }}><X size={16} /></button>}</div>
                  </Field>
                  <Field label="Organization Description" optional>
                    <div className="organizer-description-heading"><span>{Math.max(0, 500 - form.description.length)} left</span><button className="organizer-setup-ai" type="button" disabled title="AI writing is not configured for this workspace"><Sparkles size={15} /> Generate with AI</button></div>
                    <textarea maxLength={500} rows={5} value={form.description} onChange={event => setForm(current => ({ ...current, description: event.target.value }))} placeholder="Describe your organization, the experiences you create, and the communities you serve." />
                    <span className="organizer-setup-character-count">{form.description.length} characters</span>
                  </Field>
                </Section>

                <Section number="02" title="Branding" description="Add the images and media people will see on your organization page.">
                  <div className="organizer-setup-field-row organizer-setup-upload-grid">
                    <div className="organizer-setup-upload-field">
                      <div><strong>Organization Logo <i aria-hidden="true">*</i></strong><p>Square image, 500 × 500 px recommended. Max 5 MB.</p></div>
                      <div className="organizer-setup-upload-card organizer-setup-upload-card-logo">
                        {form.organizationLogo?.url ? <img src={form.organizationLogo.url} alt="Organization logo preview" /> : <ImagePlus size={30} />}
                        <label className="organizer-file-button"><input type="file" accept="image/jpeg,image/png,image/webp,image/gif" required={!form.organizationLogo?.url} onChange={event => { const file = event.currentTarget.files?.[0]; event.currentTarget.value = ''; if (file) void uploadOne(file, 'logo') }} /><Upload size={16} />{uploading.includes('logo') ? 'Uploading…' : form.organizationLogo ? 'Replace Logo' : 'Upload Logo'}</label>
                        {form.organizationLogo && <button type="button" className="organizer-setup-remove-file" aria-label="Remove organization logo" onClick={() => { const current = form.organizationLogo; setForm(value => ({ ...value, organizationLogo: null })); void removeUpload(current) }}><X size={16} /></button>}
                      </div>
                    </div>
                    <div className="organizer-setup-upload-field">
                      <div><strong>Background Image <i aria-hidden="true">*</i></strong><p>Used as a blurred backdrop. Wide image, 1920 × 1080 px recommended. Max 5 MB.</p></div>
                      <div className="organizer-setup-upload-card organizer-setup-upload-card-background">
                        {form.backgroundImage?.url ? <img src={form.backgroundImage.url} alt="Organization background preview" /> : <ImagePlus size={30} />}
                        <label className="organizer-file-button"><input type="file" accept="image/jpeg,image/png,image/webp,image/gif" required={!form.backgroundImage?.url} onChange={event => { const file = event.currentTarget.files?.[0]; event.currentTarget.value = ''; if (file) void uploadOne(file, 'background') }} /><Upload size={16} />{uploading.includes('background') ? 'Uploading…' : form.backgroundImage ? 'Replace Banner' : 'Upload Banner'}</label>
                        {form.backgroundImage && <button type="button" className="organizer-setup-remove-file" aria-label="Remove background image" onClick={() => { const current = form.backgroundImage; setForm(value => ({ ...value, backgroundImage: null })); void removeUpload(current) }}><X size={16} /></button>}
                      </div>
                    </div>
                  </div>
                  <Field label="Supporting Images" optional group hint="Photos from past events, your venue, or your team. Shown in a gallery separate from the banner. Up to 5 images, 5 MB each. JPG, PNG, WEBP, or GIF.">
                    <div className="organizer-setup-dropzone" onDragOver={event => event.preventDefault()} onDrop={handleSupportingDrop}>
                      <ImagePlus size={24} /><strong>Drop images or click to upload</strong><span>{form.supportingImages.length} of 5</span>
                      <label className="organizer-file-button"><input type="file" multiple disabled={uploading.includes('supporting')} accept="image/jpeg,image/png,image/webp,image/gif" onChange={event => { const files = event.currentTarget.files; event.currentTarget.value = ''; if (files?.length) void uploadSupporting(files) }} /><Upload size={16} />{uploading.includes('supporting') ? 'Uploading…' : 'Choose Images'}</label>
                    </div>
                    {!!form.supportingImages.length && <div className="organizer-setup-gallery">{form.supportingImages.map((image, index) => <div className="organizer-setup-gallery-item" key={image.path}><img src={image.url} alt={`Supporting image ${index + 1}`} /><button type="button" aria-label={`Remove supporting image ${index + 1}`} onClick={() => { setForm(current => ({ ...current, supportingImages: current.supportingImages.filter((_, itemIndex) => itemIndex !== index) })); void removeUpload(image) }}><X size={15} /></button></div>)}</div>}
                  </Field>
                  <Field label="Organization Video" optional hint="YouTube, Vimeo, or Dailymotion links only. Cloud-drive links are not supported."><input type="url" value={form.videoUrl} onChange={event => setForm(current => ({ ...current, videoUrl: event.target.value }))} placeholder="https://www.youtube.com/watch?v=..." /></Field>
                </Section>

                <Section number="03" title="Visibility" description="Choose who can discover your organization.">
                  <fieldset className="organizer-setup-visibility">
                    <legend>Who Can See This Organization?</legend>
                    <div className="organizer-setup-choice-row">
                      <label className={`organizer-setup-visibility-choice${form.visibility === 'public' ? ' is-selected' : ''}`}><input type="radio" name="organization-visibility" value="public" checked={form.visibility === 'public'} onChange={() => setForm(current => ({ ...current, visibility: 'public' }))} /><span><strong>Public</strong><small>Listed on the MOOKH marketplace and discoverable by anyone.</small></span></label>
                      <label className={`organizer-setup-visibility-choice${form.visibility === 'private' ? ' is-selected' : ''}`}><input type="radio" name="organization-visibility" value="private" checked={form.visibility === 'private'} onChange={() => setForm(current => ({ ...current, visibility: 'private' }))} /><span><strong>Private</strong><small>Not shown on the public marketplace.</small></span></label>
                    </div>
                  </fieldset>
                </Section>

                <Section number="04" title="Contact & Online Presence" description="These details will be shown publicly so attendees can reach you. Use a contact email and phone you are comfortable sharing.">
                  <div className="organizer-setup-field-row">
                    <Field label="Email"><input required type="email" autoComplete="email" value={form.organizationEmail} onChange={event => setForm(current => ({ ...current, organizationEmail: event.target.value }))} placeholder="Enter Email" /></Field>
                    <Field label="Phone" optional><input type="tel" autoComplete="tel" value={form.organizationPhone} onChange={event => setForm(current => ({ ...current, organizationPhone: event.target.value }))} placeholder="+254 712 345 678" /></Field>
                  </div>
                  <div className="organizer-setup-social-heading"><div><strong>Social Links</strong><small>Share the profiles your audience can follow.</small></div><button type="button" onClick={addSocialLink}><Plus size={16} /> Add Social Link</button></div>
                  <div className="organizer-setup-social-list">{form.socialLinks.map(link => <div className="organizer-setup-social-row" key={link.id}><select aria-label="Social platform" value={link.platform} onChange={event => updateSocialLink(link.id, 'platform', event.target.value)}>{SOCIAL_PLATFORMS.map(platform => <option key={platform} value={platform}>{platform}</option>)}</select><input type="url" aria-label={`${link.platform} URL`} placeholder="https://" value={link.url} onChange={event => updateSocialLink(link.id, 'url', event.target.value)} /><button type="button" aria-label={`Remove ${link.platform} link`} onClick={() => setForm(current => ({ ...current, socialLinks: current.socialLinks.filter(item => item.id !== link.id) }))}><X size={17} /></button></div>)}</div>
                </Section>

                <details className="organizer-setup-applicant-details">
                  <summary>Applicant details</summary>
                  <p>Used by the review team to identify the person submitting this application.</p>
                  <div className="organizer-setup-field-row">
                    <Field label="Applicant name" optional><input value={form.applicantName} onChange={event => setForm(current => ({ ...current, applicantName: event.target.value }))} placeholder="Your full name" /></Field>
                    <Field label="Position" optional><input value={form.applicantPosition} onChange={event => setForm(current => ({ ...current, applicantPosition: event.target.value }))} placeholder="Director, manager, or owner" /></Field>
                  </div>
                  <Field label="Applicant phone" optional><input type="tel" value={form.applicantPhone} onChange={event => setForm(current => ({ ...current, applicantPhone: event.target.value }))} placeholder="Your contact number" /></Field>
                </details>

                <label className="organizer-setup-declaration"><input type="checkbox" required checked={form.declaration} onChange={event => setForm(current => ({ ...current, declaration: event.target.checked }))} /><span>I have read and agree to the <strong>Organiser Agreement</strong> and <strong>Data Processing Addendum</strong>.</span></label>
                <div className="organizer-setup-actions">
                  <button type="button" disabled={saving || uploading.length > 0} className="organizer-setup-secondary" onClick={() => void saveDraft(false)}>{saving ? 'Saving…' : 'Save draft'}</button>
                  <button type="submit" disabled={saving || uploading.length > 0}>{saving ? 'Submitting…' : <>Submit for review <ArrowRight size={16} /></>}</button>
                </div>
              </>
            )}
          </form>
        </div>
        <button type="button" className="organizer-setup-back" onClick={() => navigate('dashboard')}>Back to your dashboard</button>
      </div>
      </section>
          </div>
        </main>
      </div>
    </div>
  )
}
