import { useState, useEffect, useRef } from 'react'
import { useAuth } from './context/AuthContext'
import AgentTicketPage from './pages/AgentTicketPage'
import OrganizerDashboardPage from './pages/OrganizerDashboardPage'
import AgentDashboardPage from './pages/AgentDashboardPage'
import AdminDashboardPage from './pages/AdminDashboardPage'
import OrganizerSetupPage from './pages/OrganizerSetupPage'
import { QPassaMark } from './components/QPassaMark'
import { supabase } from './lib/supabase'
import i18n from './lib/i18n'
import { getCookiePreferences, hasSavedCookieConsent, resetCookiePreferences, saveCookiePreferences, type CookiePreferences } from './lib/cookies'
import { configureConsentTracking, trackConsentedPageView } from './lib/consentedTracking'

type PublicPlatformSettings = { google_analytics_id: string; meta_pixel_id: string }
const DEFAULT_PUBLIC_PLATFORM_SETTINGS: PublicPlatformSettings = { google_analytics_id: '', meta_pixel_id: '' }

type Page =
  | 'agent-ticket'
  | 'dashboard'
  | 'agent-dashboard'
  | 'admin-dashboard'
  | 'organizer-setup'

const PAGE_PATHS: Record<Page, string> = {
  'agent-ticket': '/agent-ticket',
  dashboard: '/dashboard',
  'agent-dashboard': '/agent-dashboard/overview',
  'admin-dashboard': '/admin-dashboard',
  'organizer-setup': '/organizer-setup',
}

const PATH_PAGES = Object.entries(PAGE_PATHS).reduce<Record<string, Page>>((pages, [page, path]) => {
  pages[path] = page as Page
  return pages
}, {})

function pageFromPath(pathname: string): Page {
  const normalizedPath = pathname.replace(/\/$/, '') || '/'
  if (normalizedPath === '/dashboard' || normalizedPath.startsWith('/dashboard/')) return 'dashboard'
  if (normalizedPath === '/agent-dashboard' || normalizedPath.startsWith('/agent-dashboard/')) return 'agent-dashboard'
  if (normalizedPath === '/admin-dashboard' || normalizedPath.startsWith('/admin-dashboard/')) return 'admin-dashboard'
  if (normalizedPath === '/agent-ticket') return 'agent-ticket'
  return PATH_PAGES[normalizedPath] ?? 'dashboard'
}

function pathForPage(page: Page) { return PAGE_PATHS[page] }

export default function App() {
  const { user, profile, loading, profileLoading, agentAssignments, agentInvitations, isPlatformAdmin } = useAuth()
  const [page, setPage] = useState<Page>(() => pageFromPath(window.location.pathname))
  const [keepOrganizerDashboardMounted, setKeepOrganizerDashboardMounted] = useState(() => pageFromPath(window.location.pathname) === 'dashboard')
  const [keepAgentDashboardMounted, setKeepAgentDashboardMounted] = useState(() => pageFromPath(window.location.pathname) === 'agent-dashboard')
  const [keepAdminDashboardMounted, setKeepAdminDashboardMounted] = useState(() => pageFromPath(window.location.pathname) === 'admin-dashboard')
  const dashboardPaths = useRef({
    organizer: window.location.pathname.startsWith('/dashboard') ? window.location.pathname : '/dashboard/analytics',
    agent: window.location.pathname.startsWith('/agent-dashboard') ? window.location.pathname : '/agent-dashboard/overview',
    admin: window.location.pathname.startsWith('/admin-dashboard') ? window.location.pathname : '/admin-dashboard',
  })
  const [ticketData, setTicketData] = useState<any>(null)
  const [checkoutEventId, setCheckoutEventId] = useState<string | null>(null)
  const [publicPlatformSettings, setPublicPlatformSettings] = useState<PublicPlatformSettings>(DEFAULT_PUBLIC_PLATFORM_SETTINGS)
  useEffect(() => {
    let isMounted = true

    const loadPublicPlatformSettings = async () => {
      const { data } = await supabase.rpc('get_public_platform_checkout_settings')
      const settings = Array.isArray(data) ? data[0] : data
      if (!isMounted || !settings) return

      setPublicPlatformSettings({
        google_analytics_id: settings.google_analytics_id ?? '',
        meta_pixel_id: settings.meta_pixel_id ?? '',
      })
    }

    const refreshPublicPlatformSettings = () => {
      void loadPublicPlatformSettings()
    }

    void loadPublicPlatformSettings()
    window.addEventListener('tiketi:platform-settings-updated', refreshPublicPlatformSettings)

    return () => {
      isMounted = false
      window.removeEventListener('tiketi:platform-settings-updated', refreshPublicPlatformSettings)
    }
  }, [page])

  useEffect(() => {
    const handlePopState = () => setPage(pageFromPath(window.location.pathname))
    window.addEventListener('popstate', handlePopState)
    return () => window.removeEventListener('popstate', handlePopState)
  }, [])

  useEffect(() => {
    window.scrollTo({ top: 0, behavior: 'smooth' })
  }, [page])

  const navigate = (target: string, extra?: unknown) => {
    if (target === 'agent-dashboard' || target === 'agent-ticket') {
      window.history.replaceState({}, '', '/dashboard')
      setPage('dashboard')
      return
    }
    if (target === 'auth-organizer') {
      window.location.assign(user ? '/dashboard' : '/?openSignIn=organizer')
      return
    }
    const p = target as Page
    if (page === 'dashboard' && window.location.pathname.startsWith('/dashboard')) dashboardPaths.current.organizer = window.location.pathname
    if (page === 'agent-dashboard' && window.location.pathname.startsWith('/agent-dashboard')) dashboardPaths.current.agent = window.location.pathname
    if (page === 'admin-dashboard' && window.location.pathname.startsWith('/admin-dashboard')) dashboardPaths.current.admin = window.location.pathname
    if (p === 'dashboard') setKeepOrganizerDashboardMounted(true)
    if (p === 'agent-dashboard') setKeepAgentDashboardMounted(true)
    if (p === 'admin-dashboard') setKeepAdminDashboardMounted(true)
    if (p === 'agent-ticket' && extra) setTicketData(extra)
    setPage(p)
    const path = p === 'dashboard' && page !== 'dashboard'
      ? dashboardPaths.current.organizer
      : p === 'agent-dashboard' && page !== 'agent-dashboard'
        ? dashboardPaths.current.agent
        : p === 'admin-dashboard' && page !== 'admin-dashboard'
          ? dashboardPaths.current.admin
          : pathForPage(p)
    if (path && window.location.pathname !== path) window.history.pushState({}, '', path)
  }

  const [cookiePreferences, setCookiePreferences] = useState<CookiePreferences>(() => getCookiePreferences())
  const [showCookieBanner, setShowCookieBanner] = useState<boolean>(() => !hasSavedCookieConsent())
  const lastTrackedRoute = useRef('')

  useEffect(() => {
    configureConsentTracking({
      preferences: cookiePreferences,
      googleAnalyticsId: publicPlatformSettings.google_analytics_id,
      metaPixelId: publicPlatformSettings.meta_pixel_id,
    })

    const path = `${window.location.pathname}${window.location.hash}`
    trackConsentedPageView(path, document.title)
    const canTrack = (cookiePreferences.analytics && Boolean(publicPlatformSettings.google_analytics_id))
      || (cookiePreferences.marketing && Boolean(publicPlatformSettings.meta_pixel_id))
    if (!canTrack) {
      lastTrackedRoute.current = ''
      return
    }

    const routeKey = `${page}:${path}`
    if (lastTrackedRoute.current === routeKey) return
    lastTrackedRoute.current = routeKey
  }, [page, cookiePreferences.analytics, cookiePreferences.marketing, publicPlatformSettings.google_analytics_id, publicPlatformSettings.meta_pixel_id])

  const applyCookiePreferences = (next: Partial<CookiePreferences>) => {
    const merged = saveCookiePreferences(next)
    setCookiePreferences(merged)
    setShowCookieBanner(false)
  }

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-screen" style={{ background: 'var(--background)' }}>
        <div className="flex flex-col items-center gap-4">
          <div className="flex items-center gap-2 text-[20px] font-bold leading-6" style={{ fontFamily: 'Satoshi, sans-serif', color: 'var(--foreground)' }}><QPassaMark className="h-6 w-6" /><span>QPassa</span></div>
          <div className="w-6 h-6 rounded-full border-2 border-t-transparent animate-spin" style={{ borderColor: 'var(--primary)', borderTopColor: 'transparent' }} />
        </div>
      </div>
    )
  }

  // Auth pages — full screen, no nav
  return (
    <div style={{ background: 'var(--background)', minHeight: '100vh' }}>

      {showCookieBanner && (
        <div className="fixed bottom-4 right-4 z-[80] w-full max-w-sm px-4">
          <div className="rounded-2xl border border-white/10 bg-[#101413]/95 p-4 shadow-2xl backdrop-blur-xl" style={{ borderColor: 'rgba(255,255,255,0.08)' }}>
            <p className="text-[10px] font-black uppercase tracking-[0.24em]" style={{ color: 'var(--primary)' }}>{i18n.t('Privacy')}</p>
            <h3 className="mt-2 text-base font-bold leading-5">{i18n.t('Are you okay with cookies?')}</h3>
            <p className="mt-2 text-sm leading-5" style={{ color: 'var(--muted-foreground)' }}>
              {i18n.t('We use cookies to keep the app working, improve your experience, and remember your preferences.')}
            </p>

            <div className="mt-4 flex flex-wrap gap-2">
              <button type="button" onClick={() => { setCookiePreferences(resetCookiePreferences()); setShowCookieBanner(false) }} className="flex-1 rounded-xl border px-3 py-2 text-sm font-semibold" style={{ background: 'transparent', borderColor: 'rgba(255,255,255,0.12)', color: 'var(--foreground)' }}>
                {i18n.t('Necessary only')}
              </button>
              <button type="button" onClick={() => applyCookiePreferences({ analytics: true, marketing: true, personalization: true })} className="flex-1 rounded-xl px-3 py-2 text-sm font-bold" style={{ background: 'var(--primary)', color: '#000' }}>
                {i18n.t('Accept all')}
              </button>
            </div>
          </div>
        </div>
      )}

      {page === 'agent-ticket' && ticketData && <AgentTicketPage data={ticketData as any} navigate={navigate} />}
      {page === 'organizer-setup' && <OrganizerSetupPage navigate={navigate} />}
      {(page === 'dashboard' || keepOrganizerDashboardMounted) && (
        <div style={{ display: page === 'dashboard' ? 'block' : 'none', width: '100%', minHeight: '100vh' }}>
          {!user
            ? <div className="flex items-center justify-center min-h-screen flex-col gap-4 pt-16">
                <p className="text-xl font-bold">Sign in to access the dashboard</p>
                <button onClick={() => navigate('auth-organizer')} className="px-6 py-3 rounded-xl font-bold" style={{ background: 'var(--primary)', color: '#fff' }}>Sign in as Organizer</button>
              </div>
            : profileLoading
                ? null
              : <OrganizerDashboardPage navigate={navigate} />
          }
        </div>
      )}
      {(page === 'admin-dashboard' || keepAdminDashboardMounted) && (
        <div style={{ display: page === 'admin-dashboard' ? 'block' : 'none', width: '100%', minHeight: '100vh' }}>
          {!user
            ? <div className="flex min-h-screen items-center justify-center flex-col gap-4 pt-16"><p className="text-xl font-bold">Sign in to access admin tools</p><button onClick={() => navigate('auth-organizer')} className="px-6 py-3 rounded-xl font-bold" style={{ background: 'var(--primary)', color: '#fff' }}>Sign In</button></div>
            : profileLoading
              ? <div className="flex min-h-screen items-center justify-center"><div className="w-8 h-8 rounded-full border-2 border-t-transparent animate-spin" style={{ borderColor: 'var(--primary)', borderTopColor: 'transparent' }} /></div>
              : isPlatformAdmin
                ? <AdminDashboardPage navigate={navigate} />
                : <div className="flex min-h-screen items-center justify-center flex-col gap-4"><p className="text-xl font-bold">Admin access required.</p><p className="text-sm" style={{ color: 'var(--muted-foreground)' }}>This account does not have platform admin privileges.</p></div>
          }
        </div>
      )}
      {(page === 'agent-dashboard' || keepAgentDashboardMounted) && (
        <div style={{ display: page === 'agent-dashboard' ? 'block' : 'none', width: '100%', minHeight: '100vh' }}>
          {!user
            ? <div className="flex min-h-screen items-center justify-center flex-col gap-4 pt-16"><p className="text-xl font-bold">Sign in to access agent tools</p><button onClick={() => navigate('auth-organizer')} className="px-6 py-3 rounded-xl font-bold" style={{ background: 'var(--primary)', color: '#fff' }}>Sign In</button></div>
            : profileLoading
              ? <div className="flex min-h-screen items-center justify-center"><div className="w-8 h-8 rounded-full border-2 border-t-transparent animate-spin" style={{ borderColor: 'var(--primary)', borderTopColor: 'transparent' }} /></div>
              : agentAssignments.length > 0 || agentInvitations.length > 0
                ? <AgentDashboardPage navigate={navigate} />
                : <div className="flex min-h-screen items-center justify-center flex-col gap-4"><p className="text-xl font-bold">Agent access required.</p><p className="text-sm" style={{ color: 'var(--muted-foreground)' }}>This account does not have an active agent assignment.</p></div>
          }
        </div>
      )}
    </div>
  )
}
