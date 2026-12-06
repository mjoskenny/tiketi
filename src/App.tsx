import { lazy, Suspense, useState, useEffect, useRef } from 'react'
import { ArrowRight, Moon, Sun } from 'lucide-react'
import { useAuth } from './context/AuthContext'
import { QPassaMark } from './components/QPassaMark'
import { SignInModal } from '../attendee-platform/src/app/sign-in'
import { supabase } from './lib/supabase'
import i18n from './lib/i18n'
import { getCookiePreferences, hasSavedCookieConsent, resetCookiePreferences, saveCookiePreferences, type CookiePreferences } from './lib/cookies'
import { configureConsentTracking, trackConsentedPageView } from './lib/consentedTracking'

const OrganizerDashboardPage = lazy(() => import('./pages/OrganizerDashboardPage'))
const AdminDashboardPage = lazy(() => import('./pages/AdminDashboardPage'))
const OrganizerSetupPage = lazy(() => import('./pages/OrganizerSetupPage'))

type PublicPlatformSettings = { google_analytics_id: string; meta_pixel_id: string }
const DEFAULT_PUBLIC_PLATFORM_SETTINGS: PublicPlatformSettings = { google_analytics_id: '', meta_pixel_id: '' }

type Page =
  | 'dashboard'
  | 'organizer-landing'
  | 'admin-dashboard'
  | 'organizer-setup'

const PAGE_PATHS: Record<Page, string> = {
  dashboard: '/dashboard',
  'organizer-landing': '/organizer',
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
  if (normalizedPath === '/admin-dashboard' || normalizedPath.startsWith('/admin-dashboard/')) return 'admin-dashboard'
  return PATH_PAGES[normalizedPath] ?? 'dashboard'
}

function pathForPage(page: Page) { return PAGE_PATHS[page] }

export default function App() {
  const { user, profile, loading, profileLoading, isPlatformAdmin } = useAuth()
  const [page, setPage] = useState<Page>(() => pageFromPath(window.location.pathname))
  const [keepOrganizerDashboardMounted, setKeepOrganizerDashboardMounted] = useState(() => pageFromPath(window.location.pathname) === 'dashboard')
  const [keepAdminDashboardMounted, setKeepAdminDashboardMounted] = useState(() => pageFromPath(window.location.pathname) === 'admin-dashboard')
  const dashboardPaths = useRef({
    organizer: window.location.pathname.startsWith('/dashboard') ? window.location.pathname : '/dashboard/analytics',
    admin: window.location.pathname.startsWith('/admin-dashboard') ? window.location.pathname : '/admin-dashboard',
  })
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
    if (page !== 'dashboard' || loading || user) return
    window.history.replaceState({}, '', PAGE_PATHS['organizer-landing'])
    setPage('organizer-landing')
  }, [page, loading, user])

  useEffect(() => {
    window.scrollTo({ top: 0, behavior: 'smooth' })
  }, [page])

  const navigate = (target: string, _extra?: unknown) => {
    const p = target as Page
    if (page === 'dashboard' && window.location.pathname.startsWith('/dashboard')) dashboardPaths.current.organizer = window.location.pathname
    if (page === 'admin-dashboard' && window.location.pathname.startsWith('/admin-dashboard')) dashboardPaths.current.admin = window.location.pathname
    if (p === 'dashboard') setKeepOrganizerDashboardMounted(true)
    if (p === 'admin-dashboard') setKeepAdminDashboardMounted(true)
    setPage(p)
    const path = p === 'dashboard' && page !== 'dashboard'
      ? dashboardPaths.current.organizer
      : p === 'admin-dashboard' && page !== 'admin-dashboard'
          ? dashboardPaths.current.admin
          : pathForPage(p)
    if (path && window.location.pathname !== path) window.history.pushState({}, '', path)
  }

  const [cookiePreferences, setCookiePreferences] = useState<CookiePreferences>(() => getCookiePreferences())
  const [showOrganizerSignIn, setShowOrganizerSignIn] = useState(false)
  const [organizerLandingTheme, setOrganizerLandingTheme] = useState<'dark' | 'light'>(() => document.documentElement.dataset.theme === 'light' ? 'light' : 'dark')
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

  const toggleOrganizerLandingTheme = () => {
    const next = organizerLandingTheme === 'dark' ? 'light' : 'dark'
    document.documentElement.dataset.theme = next
    window.localStorage.setItem('qpassa-theme', next)
    setOrganizerLandingTheme(next)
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

      {page === 'organizer-setup' && <Suspense fallback={null}><OrganizerSetupPage navigate={navigate} /></Suspense>}
      {page === 'organizer-landing' && !user && (
        <main className="organizer-minimal-page">
          <header className="organizer-minimal-header">
            <a href="/" className="organizer-minimal-brand"><QPassaMark className="organizer-minimal-logo" /><span>QPassa</span></a>
            <button type="button" className="organizer-minimal-theme" aria-label={`Switch to ${organizerLandingTheme === 'dark' ? 'light' : 'dark'} mode`} onClick={toggleOrganizerLandingTheme}>{organizerLandingTheme === 'dark' ? <Sun size={17} /> : <Moon size={17} />}</button>
          </header>
          <section className="organizer-minimal-content">
            <div className="organizer-minimal-intro">
              <h1>Your events,<br /><span>made simple.</span></h1>
              <p className="organizer-minimal-description">Create, manage, and welcome people to the moments that matter.</p>
              <div className="organizer-minimal-tags" aria-label="Event types"><span>♪ &nbsp; Live music</span><span>✳ &nbsp; Community</span><span>✦ &nbsp; Good times</span></div>
            </div>
            <div className="organizer-minimal-card">
              <p className="organizer-minimal-card-eyebrow">WELCOME TO QPASSA</p>
              <h2>Make it a good one.</h2>
              <p>Sign in to pick up where you left off, or create your organizer account.</p>
              <button type="button" className="organizer-minimal-signin" onClick={() => setShowOrganizerSignIn(true)}>Continue <ArrowRight size={17} /></button>
              <span className="organizer-minimal-card-note">One account for every event.</span>
            </div>
          </section>
          {showOrganizerSignIn && <SignInModal audience="organizer" onClose={() => setShowOrganizerSignIn(false)} />}
        </main>
      )}
      {page === 'organizer-landing' && user && <div className="organizer-sign-in-gate organizer-minimal-page"><header className="organizer-minimal-header"><a href="/" className="organizer-minimal-brand"><QPassaMark className="organizer-minimal-logo" /><span>QPassa</span></a><button type="button" className="organizer-minimal-theme" aria-label={`Switch to ${organizerLandingTheme === 'dark' ? 'light' : 'dark'} mode`} onClick={toggleOrganizerLandingTheme}>{organizerLandingTheme === 'dark' ? <Sun size={17} /> : <Moon size={17} />}</button></header><section className="organizer-minimal-content"><div className="organizer-minimal-intro"><h1>Welcome<br /><span>back.</span></h1><p className="organizer-minimal-description">Continue to your events, tickets, and audience tools.</p></div><div className="organizer-minimal-card"><p className="organizer-minimal-card-eyebrow">GOOD TO SEE YOU</p><h2>Your next event awaits.</h2><p>Pick up where you left off and keep the good things moving.</p><button type="button" className="organizer-minimal-signin" onClick={() => navigate('dashboard')}><span className="organizer-continue-label">Continue as {profile?.full_name || user.email?.split('@')[0] || 'you'}</span><ArrowRight size={17} /></button><span className="organizer-minimal-card-note">Signed in as {user.email}</span></div></section></div>}
      {(page === 'dashboard' || keepOrganizerDashboardMounted) && (
        <div style={{ display: page === 'dashboard' ? 'block' : 'none', width: '100%', minHeight: '100vh' }}>
          {!user
            ? null
            : profileLoading
                ? null
              : <Suspense fallback={null}><OrganizerDashboardPage navigate={navigate} /></Suspense>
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
                ? <Suspense fallback={null}><AdminDashboardPage navigate={navigate} /></Suspense>
                : <div className="flex min-h-screen items-center justify-center flex-col gap-4"><p className="text-xl font-bold">Admin access required.</p><p className="text-sm" style={{ color: 'var(--muted-foreground)' }}>This account does not have platform admin privileges.</p></div>
          }
        </div>
      )}
    </div>
  )
}
