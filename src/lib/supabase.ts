import { createClient } from '@supabase/supabase-js'
import { projectId, publicAnonKey } from '../../utils/supabase/info'

export const supabase = createClient(
  `https://${projectId}.supabase.co`,
  publicAnonKey,
  {
    auth: {
      autoRefreshToken: true,
      persistSession: true,
      detectSessionInUrl: true,
    },
  }
)

export type UserRole = 'customer' | 'organizer' | 'admin'

export async function signInWithGoogle(redirectTo = `${window.location.origin}/`) {
  const { error } = await supabase.auth.signInWithOAuth({
    provider: 'google',
    options: {
      redirectTo,
      queryParams: { prompt: 'select_account' },
    },
  })
  if (error) throw error
}

export async function signOut() {
  const { error } = await supabase.auth.signOut()
  if (error) throw error
}

export async function signInWithEmailPassword(email: string, password: string) {
  const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim().toLowerCase(), password })
  if (error) throw error
  return data
}

export async function signUpWithEmailPassword(email: string, password: string, fullName: string, emailRedirectTo = window.location.origin + '/', ageConfirmed = false) {
  const { data, error } = await supabase.auth.signUp({
    email: email.trim().toLowerCase(),
    password,
    options: {
      emailRedirectTo,
        data: { full_name: fullName.trim(), intent: 'customer', role: 'customer', qpassa_age_confirmed: ageConfirmed, qpassa_age_confirmed_at: ageConfirmed ? new Date().toISOString() : null },
    },
  })
  if (error) throw error
  return data
}

export async function getCurrentProfile() {
  const { data: { user } } = await supabase.auth.getUser()
  if (!user) return null

  const { data } = await supabase.from('profiles').select('*').eq('id', user.id).single()
  return data
}
