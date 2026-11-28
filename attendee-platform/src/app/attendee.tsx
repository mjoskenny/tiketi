import { useEffect, useRef, useState, type ReactNode } from 'react';
import { NavLink } from 'react-router';
import { AccountNavigation, AppIcon } from './navigation';
import { Brand } from './brand';
import { useAuth } from '../../../src/context/AuthContext';
import { requestSignIn } from './auth-request';
import { useAttendeeData } from './data';
import { supabase } from '../../../src/lib/supabase';

export function readLocal<T,>(key: string, fallback: T): T {
  try { return JSON.parse(localStorage.getItem(key) || 'null') ?? fallback; } catch { return fallback; }
}

export function Modal({ title, onClose, children, className = '', id, headerContent }: { title: string; onClose: () => void; children: ReactNode; className?: string; id?: string; headerContent?: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    const previousOverflow = document.body.style.overflow;
    const previousFocus = document.activeElement as HTMLElement | null;
    dialog?.showModal();
    document.body.style.overflow = 'hidden';
    return () => { dialog?.close(); document.body.style.overflow = previousOverflow; previousFocus?.focus(); };
  }, []);
  return <dialog id={id} ref={ref} className={`attendee-dialog ${className}`} aria-label={title} onCancel={e => { e.preventDefault(); onClose(); }} onClick={e => { if (e.target === e.currentTarget) onClose(); }}>
    <div className="modal-surface"><header className="modal-heading"><div className="modal-heading-content">{headerContent ?? <span className="modal-heading-title">{title}</span>}</div><button type="button" className="modal-close" aria-label={`Close ${title}`} onClick={onClose}>×</button></header>{children}</div>
  </dialog>;
}

export function ProfilePage() {
  const { user, profile, refreshProfile } = useAuth();
  const attendeeData = useAttendeeData();
  const [name, setName] = useState(profile?.full_name ?? '');
  const [phone, setPhone] = useState(profile?.phone ?? '');
  const [message, setMessage] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [securityMessage, setSecurityMessage] = useState('');
  const [passwordSaving, setPasswordSaving] = useState(false);
  const [deletionMessage, setDeletionMessage] = useState('');
  const [deletionSaving, setDeletionSaving] = useState(false);
  const recommendations = Boolean((profile?.preferences as Record<string, unknown> | null)?.attendee_event_recommendations ?? true);
  useEffect(() => { setName(profile?.full_name ?? ''); setPhone(profile?.phone ?? ''); }, [profile?.id, profile?.full_name, profile?.phone]);
  async function saveProfile(event: React.FormEvent) {
    event.preventDefault();
    if (!user || !profile) return;
    setMessage('Saving…');
    const preferences = { ...(profile.preferences ?? {}), attendee_event_recommendations: recommendations };
    const { error } = await supabase.from('profiles').update({ full_name: name.trim(), phone: phone.trim() || null, preferences }).eq('id', user.id);
    if (error) { setMessage(error.message); return; }
    await refreshProfile();
    setMessage('Profile saved to your QPassa account.');
  }
  async function savePassword(event: React.FormEvent) {
    event.preventDefault();
    if (newPassword.length < 8) { setSecurityMessage('Use a password with at least 8 characters.'); return; }
    if (newPassword !== confirmPassword) { setSecurityMessage('The passwords do not match.'); return; }
    setPasswordSaving(true);
    setSecurityMessage('');
    try {
      const { error } = await supabase.auth.updateUser({ password: newPassword });
      if (error) { setSecurityMessage(error.message); return; }
      setNewPassword('');
      setConfirmPassword('');
      setSecurityMessage('Your password has been updated.');
    } catch {
      setSecurityMessage('Your password could not be updated. Please try again.');
    } finally {
      setPasswordSaving(false);
    }
  }
  async function requestAccountDeletion() {
    if (!window.confirm('Submit an account deletion request? QPassa may retain records where required for legal, security, or event-history purposes.')) return;
    setDeletionSaving(true);
    setDeletionMessage('Submitting request…');
    try {
      const { error } = await supabase.rpc('request_my_account_deletion', { p_reason: null });
      if (error) throw error;
      setDeletionMessage('Your account deletion request was submitted for review. QPassa will contact you using your account email.');
    } catch (reason) {
      setDeletionMessage(reason instanceof Error ? reason.message : 'The deletion request could not be submitted.');
    } finally {
      setDeletionSaving(false);
    }
  }
  const profileHeader = <header className="list-header page-list-header gap-3"><NavLink className="icon-button shrink-0" to="/" aria-label="Back to Discover"><span aria-hidden="true">‹</span></NavLink><h1 className="text-center">Profile</h1><NavLink className="icon-button shrink-0" to="/help" aria-label="Help and support">?</NavLink></header>;
  if (!user) return <main className="profile-page"><div className="profile-shell">{profileHeader}<h2 className="mt-4 text-3xl font-bold">Your QPassa account</h2><p className="page-header-copy">Sign in to view and update your profile.</p><button type="button" onClick={() => requestSignIn()} className="white-action mt-5">Sign in</button></div></main>;
  return <main className="profile-page"><div className="profile-shell">{profileHeader}<p className="page-header-copy">Your account details, saved events, and QPassa activity.</p><AccountNavigation />
    <div className="profile-layout">
      <aside className="profile-panel member-card"><div className="member-topline"><span className="member-wordmark"><Brand /></span><span className="member-account-badge">QPASSA ACCOUNT</span></div><div className="member-identity">
        <div className="member-monogram" aria-hidden="true">{(profile?.full_name || user.email || 'Q').trim().split(/\s+/).slice(0, 2).map(part => part[0]).join('') || 'Q'}<span><AppIcon name="compass" size={16} /></span></div>
        <p className="profile-eyebrow">YOUR QPASSA ACCOUNT</p><h2>{profile?.full_name || 'QPassa attendee'}</h2><p className="member-location"><AppIcon name="location" size={16} />{user.email}</p>
      </div><div className="member-metrics">{([
        { value: attendeeData.favoriteEventIds.length, label: 'Saved', to: '/saved', icon: 'bookmark' },
        { value: attendeeData.followedOrganizerIds.length, label: 'Following', to: '/organizers', icon: 'users' },
        { value: attendeeData.orders.length, label: 'Orders', to: '/orders', icon: 'ticket' },
      ] as const).map(({ value, label, to, icon }) => <NavLink key={label} to={to}><AppIcon name={icon} size={19} /><strong>{String(value).padStart(2, '0')}</strong><span>{label}</span></NavLink>)}</div>
      <NavLink className="member-discover" to="/organizers"><span>Meet your next favorite organiser<small>Find the people behind QPassa events.</small></span><AppIcon name="arrow" size={22} /></NavLink><p className="member-disclaimer">Your account activity is synced with QPassa.</p></aside>
      <form className="profile-panel" onSubmit={saveProfile}><p className="profile-eyebrow">PROFILE SETTINGS</p><h2 className="text-2xl font-bold">Personal details</h2><div className="mt-6 space-y-5">
        <label className="attendee-field"><span>Full name</span><input required value={name} onChange={e => { setMessage(''); setName(e.target.value); }} /></label>
        <label className="attendee-field"><span>Email address</span><input type="email" value={user.email ?? ''} readOnly /></label>
        <label className="attendee-field"><span>Phone number</span><input type="tel" value={phone} onChange={e => { setMessage(''); setPhone(e.target.value); }} /></label>
      </div><label className="mt-6 flex items-start gap-3 text-sm leading-relaxed"><input className="mt-1" type="checkbox" checked={recommendations} onChange={e => { setMessage(''); void supabase.from('profiles').update({ preferences: { ...(profile?.preferences ?? {}), attendee_event_recommendations: e.target.checked } }).eq('id', user.id).then(({ error }) => setMessage(error ? error.message : 'Preference saved to your QPassa account.')).then(() => refreshProfile()); }} /><span>Event recommendations preference<span className="block text-[#bdbdbd]">Saved to your account profile.</span></span></label>
      <button className="white-action mt-6" type="submit">Save changes</button><p role="status" className="mt-4 min-h-5 text-sm text-[#e0e0e0]">{message}</p></form>
      <form className="profile-panel profile-security-panel" onSubmit={savePassword}>
        <p className="profile-eyebrow">ACCOUNT SECURITY</p><h2 className="text-2xl font-bold">Security &amp; password</h2>
        <p className="mt-2 text-sm text-[#bdbdbd]">Set a new password for your QPassa account.</p>
        <div className="mt-5 space-y-4">
          <label className="attendee-field"><span>New password</span><input type="password" autoComplete="new-password" minLength={8} required value={newPassword} onChange={e => { setSecurityMessage(''); setNewPassword(e.target.value); }} /></label>
          <label className="attendee-field"><span>Confirm new password</span><input type="password" autoComplete="new-password" minLength={8} required value={confirmPassword} onChange={e => { setSecurityMessage(''); setConfirmPassword(e.target.value); }} /></label>
        </div>
        <button className="white-action mt-5" type="submit" disabled={passwordSaving}>{passwordSaving ? 'Updating password…' : 'Update password'}</button>
        <p role="status" className="mt-3 min-h-5 text-sm text-[#e0e0e0]">{securityMessage}</p>
        <div className="mt-8 border-t border-white/10 pt-5"><h3 className="text-lg font-bold">Close your account</h3><p className="mt-2 text-sm leading-relaxed text-[#bdbdbd]">Submit a deletion request for review. Order and ticket records may be retained where QPassa has a lawful reason.</p><button type="button" className="secondary-action mt-4" disabled={deletionSaving} onClick={() => void requestAccountDeletion()}>{deletionSaving ? 'Submitting…' : 'Request account deletion'}</button>{deletionMessage && <p role="status" className="mt-3 text-sm text-[#e0e0e0]">{deletionMessage}</p>}</div>
      </form>
    </div>
  </div></main>;
}
