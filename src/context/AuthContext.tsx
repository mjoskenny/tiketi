import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { type User, type Session } from '@supabase/supabase-js'
import { supabase } from '../lib/supabase'
import type { Profile, Organizer, TeamMembership, AgentInvitation, AgentAssignment } from '../lib/types'

type AuthState = {
  user: User | null
  session: Session | null
  profile: Profile | null
  organizer: Organizer | null
  organizerOptions: Array<{ organizer: Organizer; membership: TeamMembership | null }>
  switchOrganizer: (organizerId: string) => void
  teamMembership: TeamMembership | null
  agentInvitations: AgentInvitation[]
  agentAssignments: AgentAssignment[]
  loading: boolean        // initial auth check in progress
  profileLoading: boolean // profile fetch in progress
  isOrganizer: boolean
  isPlatformAdmin: boolean
  refreshProfile: () => Promise<void>
}

const AuthContext = createContext<AuthState>({
  user: null,
  session: null,
  profile: null,
  organizer: null,
  organizerOptions: [],
  switchOrganizer: () => {},
  teamMembership: null,
  agentInvitations: [],
  agentAssignments: [],
  loading: true,
  profileLoading: true,
  isOrganizer: false,
  isPlatformAdmin: false,
  refreshProfile: async () => {},
})

function syntheticProfile(user: User, role: Profile['role']): Profile {
  return {
    id: user.id,
    email: user.email ?? '',
    full_name: user.user_metadata?.full_name ?? user.email?.split('@')[0] ?? 'User',
    profile_image: user.user_metadata?.profile_image ?? user.user_metadata?.avatar_url ?? null,
    avatar_url: user.user_metadata?.avatar_url ?? null,
    username: user.user_metadata?.username ?? null,
    cover_image: user.user_metadata?.cover_image ?? null,
    phone: null,
    preferences: {},
    role,
    created_at: new Date().toISOString(),
  }
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<User | null>(null)
  const [session, setSession] = useState<Session | null>(null)
  const [profile, setProfile] = useState<Profile | null>(null)
  const [isPlatformAdmin, setIsPlatformAdmin] = useState(false)
  const [organizer, setOrganizer] = useState<Organizer | null>(null)
  const [organizerOptions, setOrganizerOptions] = useState<Array<{ organizer: Organizer; membership: TeamMembership | null }>>([])
  const [teamMembership, setTeamMembership] = useState<TeamMembership | null>(null)
  const [agentInvitations, setAgentInvitations] = useState<AgentInvitation[]>([])
  const [agentAssignments, setAgentAssignments] = useState<AgentAssignment[]>([])
  const [loading, setLoading] = useState(true)
  const [profileLoading, setProfileLoading] = useState(true)
  const profileLoadUserId = useRef<string | null>(null)

  const isOrganizer = Boolean(organizer)

  const doLoadProfile = async (cachedUser: User) => {
    setProfileLoading(true)
    try {
      // Always fetch from server to get the latest metadata (not the cached JWT)
      const { data: { user: freshUser }, error: userErr } = await supabase.auth.getUser()
      const verified = (!userErr && freshUser) ? freshUser : cachedUser

      // Update user state with fresh server data
      setUser(verified)

      let role: Profile['role'] = 'customer'
      const { data: adminCheck, error: adminCheckError } = await supabase.rpc('is_platform_admin')
      const admin = !adminCheckError && adminCheck === true
      setIsPlatformAdmin(admin)
      if (admin) role = 'admin'

      const { data: ownedOrganizers } = await supabase.from('organizers')
        .select('*, profiles!organizers_user_id_fkey(id, full_name, username, profile_image, avatar_url, cover_image, email)')
        .eq('user_id', verified.id)
        .order('created_at', { ascending: true })
      const approvedOrganizers = (ownedOrganizers ?? []).filter(item => item.account_status === 'approved')

      // Migration 105 exposes only a check-in member's own active membership,
      // assigned role through RLS. Migration 106 supplies only the safe
      // organization identity fields through organizer_checkin_context.
      const { data: memberRows } = await supabase.from('organizer_members')
        .select('id, organizer_id, user_id, role_id, status, created_at, organizer_roles(id, organizer_id, name, permissions, created_at)')
        .eq('user_id', verified.id)
        .eq('status', 'active')

      const checkinCandidates = (memberRows ?? []).flatMap(value => {
        const row = value as unknown as Record<string, any>
        const memberRole = row.organizer_roles as TeamMembership['organizer_roles'] | null
        const permissions = memberRole?.permissions ?? {}
        if (
          row.status !== 'active' ||
          !(permissions.checkin === true || permissions.all === true)
        ) return []
        return [{ row, memberRole }]
      })
      const checkinOrganizerIds = [...new Set(checkinCandidates.map(({ row }) => String(row.organizer_id)))]
      const { data: checkinOrganizerRows } = checkinOrganizerIds.length
        ? await (supabase as any).from('organizer_checkin_context')
          .select('id, name, logo_url')
          .in('id', checkinOrganizerIds)
        : { data: [] }
      const checkinOrganizers = new Map<string, Organizer>(
        ((checkinOrganizerRows ?? []) as Array<Pick<Organizer, 'id' | 'name' | 'logo_url'>>)
          .map(row => [row.id, row as unknown as Organizer]),
      )

      const checkinMemberships = checkinCandidates.flatMap(({ row, memberRole }) => {
        const memberOrganizer = checkinOrganizers.get(row.organizer_id) ?? null
        if (!memberOrganizer) return []
        const scannerRole = memberRole
          ? { ...memberRole, permissions: { checkin: true } }
          : null
        return [{ ...row, organizer: memberOrganizer, organizer_roles: scannerRole } as unknown as TeamMembership]
      })

      if (!admin && (approvedOrganizers.length > 0 || checkinMemberships.length > 0)) role = 'organizer'

      // The MVP has no organizer team or agent role access.
      setAgentInvitations([])
      setAgentAssignments([])

      // Try to fetch DB profile
      const { data: prof } = await supabase
        .from('profiles')
        .select('*')
        .eq('id', verified.id)
        .single()

      let resolvedProfile: Profile
      if (prof) {
        resolvedProfile = { ...prof, role }
      } else {
        resolvedProfile = syntheticProfile(verified, role)
      }
      setProfile(resolvedProfile)

      const organizerChoices: Array<{ organizer: Organizer; membership: TeamMembership | null }> = approvedOrganizers
        .map(item => ({ organizer: item as Organizer, membership: null }))
      checkinMemberships.forEach(membership => {
        const memberOrganizer = membership.organizer
        if (memberOrganizer && !organizerChoices.some(choice => choice.organizer.id === memberOrganizer.id)) {
          organizerChoices.push({ organizer: memberOrganizer, membership })
        }
      })

      const defaultOrganizer = organizerChoices[0]?.organizer ?? null
      const savedOrganizerId = window.localStorage.getItem('qpassa-active-organizer')
      const selectedChoice = organizerChoices.find(item => item.organizer.id === savedOrganizerId)
        ?? organizerChoices.find(item => item.organizer.id === defaultOrganizer?.id)
        ?? organizerChoices[0]
        ?? null
      setOrganizerOptions(organizerChoices)
      setOrganizer(selectedChoice?.organizer ?? null)
      setTeamMembership(selectedChoice?.membership ?? null)
    } catch {
      // Network or DB failure — still show user as logged in using cached user metadata
      setIsPlatformAdmin(false)
      setProfile(syntheticProfile(cachedUser, 'customer'))
    } finally {
      setProfileLoading(false)
    }
  }

  const refreshProfile = async () => {
    if (user) await doLoadProfile(user)
  }

  const switchOrganizer = (organizerId: string) => {
    const choice = organizerOptions.find(item => item.organizer.id === organizerId)
    if (!choice) return
    setOrganizer(choice.organizer)
    setTeamMembership(choice.membership)
    window.localStorage.setItem('qpassa-active-organizer', organizerId)
  }

  useEffect(() => {
    // Hard cap: if nothing resolves in 10s, unblock the UI
    const hardTimeout = setTimeout(() => {
      setLoading(false)
      setProfileLoading(false)
    }, 10000)

    const { data: { subscription } } = supabase.auth.onAuthStateChange(async (_event, s) => {
      setSession(s)

      if (s?.user) {
        setUser(s.user)
        setLoading(false) // unblock the spinner — we know auth state

        // Hydrate once per signed-in user. Token refreshes and repeated
        // SIGNED_IN events must not restart dashboard profile loading.
        if (profileLoadUserId.current !== s.user.id || _event === 'USER_UPDATED') {
          profileLoadUserId.current = s.user.id
          // Profile hydration does not need to wait for this first-time setup.
          void handleNewUser(s.user)
          await doLoadProfile(s.user)
        }
      } else {
        profileLoadUserId.current = null
        setUser(null)
        setProfile(null)
        setIsPlatformAdmin(false)
        setOrganizer(null)
        setOrganizerOptions([])
        setTeamMembership(null)
          setAgentInvitations([])
          setAgentAssignments([])
        setLoading(false)
        setProfileLoading(false)
      }

      clearTimeout(hardTimeout)
    })

    return () => { subscription.unsubscribe(); clearTimeout(hardTimeout) }
  }, [])

  useEffect(() => {
    if (!user?.id) return

    const channel = supabase
      .channel(`profile:${user.id}`)
      .on('postgres_changes', {
        event: 'UPDATE',
        schema: 'public',
        table: 'profiles',
        filter: `id=eq.${user.id}`,
      }, payload => {
        setProfile(current => ({
          ...(current ?? syntheticProfile(user, isPlatformAdmin ? 'admin' : 'customer')),
          ...payload.new,
          role: current?.role ?? (isPlatformAdmin ? 'admin' : 'customer'),
        }))
      })
      .subscribe()

    return () => {
      void supabase.removeChannel(channel)
    }
  }, [user?.id, isPlatformAdmin])

  useEffect(() => {
    if (!user?.id || !teamMembership?.organizer_id) return

    const channel = supabase
      .channel(`team-permissions:${user.id}:${teamMembership.organizer_id}`)
      .on('postgres_changes', {
        event: '*',
        schema: 'public',
        table: 'organizer_members',
        filter: `user_id=eq.${user.id}`,
      }, () => { void doLoadProfile(user) })
      .on('postgres_changes', {
        event: '*',
        schema: 'public',
        table: 'organizer_roles',
        filter: `organizer_id=eq.${teamMembership.organizer_id}`,
      }, () => { void doLoadProfile(user) })
      .subscribe()

    return () => {
      void supabase.removeChannel(channel)
    }
  }, [user?.id, teamMembership?.organizer_id])

  return (
    <AuthContext.Provider value={{ user, session, profile, organizer, organizerOptions, switchOrganizer, teamMembership, agentInvitations, agentAssignments, loading, profileLoading, isOrganizer, isPlatformAdmin, refreshProfile }}>
      {children}
    </AuthContext.Provider>
  )
}

async function handleNewUser(user: User) {
  try {
    const { data: existing } = await supabase
      .from('profiles').select('id, role').eq('id', user.id).single()

    if (existing) return

    await supabase.from('profiles').upsert({
      id: user.id,
      email: user.email,
      full_name: user.user_metadata?.full_name ?? user.email?.split('@')[0],
      avatar_url: user.user_metadata?.profile_image ?? user.user_metadata?.avatar_url ?? null,
      role: 'customer',
    }, { onConflict: 'id' })

  } catch { /* DB tables may not exist yet */ }
}

export const useAuth = () => useContext(AuthContext)
