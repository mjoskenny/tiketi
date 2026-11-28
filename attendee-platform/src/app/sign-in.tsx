import { useEffect, useRef, useState } from 'react';
import { NavLink } from 'react-router';
import { signInWithEmailPassword, signInWithGoogle, signUpWithEmailPassword, supabase } from '../../../src/lib/supabase';
import { Modal } from './attendee';
import { Brand } from './brand';

function GoogleMark() {
  return <svg aria-hidden="true" width="20" height="20" viewBox="0 0 48 48"><path fill="#4285F4" d="M43.6 20.5H24v8h11.3a9.7 9.7 0 0 1-4.2 6.4v5.3h6.8c4-3.7 6.3-9.1 6.3-15.5 0-1.5-.2-2.8-.6-4.2Z" /><path fill="#34A853" d="M24 44c5.6 0 10.3-1.8 13.9-5l-6.8-5.3c-1.9 1.3-4.3 2.1-7.1 2.1-5.5 0-10.1-3.7-11.8-8.6H5.3v5.5A21 21 0 0 0 24 44Z" /><path fill="#FBBC05" d="M12.2 27.2a12.6 12.6 0 0 1 0-7.9v-5.5H5.3a21 21 0 0 0 0 19l6.9-5.6Z" /><path fill="#EA4335" d="M24 11c3 0 5.6 1 7.7 3l5.8-5.8A20 20 0 0 0 24 3 21 21 0 0 0 5.3 13.8l6.9 5.5A12.4 12.4 0 0 1 24 11Z" /></svg>;
}

export function SignInModal({ onClose, intent = 'signin', audience = 'attendee', initialRecovery = false }: { onClose: () => void; intent?: 'signin' | 'signup'; audience?: 'attendee' | 'organizer'; initialRecovery?: boolean }) {
  const [mode, setMode] = useState<'signin' | 'signup' | 'recover' | 'reset'>(initialRecovery ? 'reset' : intent);
  const [stage, setStage] = useState<'start' | 'email'>(initialRecovery || intent === 'signup' ? 'email' : 'start');
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [ageConfirmed, setAgeConfirmed] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const [loading, setLoading] = useState(false);
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => { heading.current?.focus(); }, [stage, mode]);

  async function continueWithGoogle() {
    setError('');
    if (!ageConfirmed) { setError('Confirm that you are at least 18 to continue.'); return; }
    try { sessionStorage.setItem('qpassa-age-attestation', new Date().toISOString()); } catch { /* Keep the declaration for this session. */ }
    setLoading(true);
    try {
      const returnTo = `${window.location.pathname}${window.location.search}`;
      const redirectPath = audience === 'organizer' ? '/dashboard' : `${returnTo.startsWith('/?openSignIn=') ? '/' : returnTo}`;
      await signInWithGoogle(`${window.location.origin}${redirectPath}`);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Google sign-in could not be started.');
      setLoading(false);
    }
  }

  async function submitCredentials(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError('');
    setMessage('');
    setLoading(true);
    try {
      if (mode === 'recover') {
        const { error } = await supabase.auth.resetPasswordForEmail(email.trim().toLowerCase(), { redirectTo: `${window.location.origin}/?passwordRecovery=true` });
        if (error) throw error;
        setMessage(`We sent a password reset link to ${email}.`);
      } else if (mode === 'reset') {
        if (password.length < 8) throw new Error('Use a password with at least 8 characters.');
        if (password !== confirmPassword) throw new Error('The passwords do not match.');
        const { error } = await supabase.auth.updateUser({ password });
        if (error) throw error;
        setMessage('Your password has been updated.');
        window.setTimeout(onClose, 900);
      } else if (mode === 'signup') {
        if (!ageConfirmed) throw new Error('Confirm that you are at least 18 to create an account.');
        const emailRedirectPath = audience === 'organizer' ? '/dashboard' : '/';
        const { session } = await signUpWithEmailPassword(email, password, name, `${window.location.origin}${emailRedirectPath}`, ageConfirmed);
        if (session) audience === 'organizer' ? window.location.assign('/dashboard') : onClose();
        else setMessage(`We sent an account confirmation link to ${email}.`);
      } else {
        await signInWithEmailPassword(email, password);
        if (audience === 'organizer') window.location.assign('/dashboard');
        else onClose();
      }
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Could not complete sign in. Please try again.');
    } finally {
      setLoading(false);
    }
  }

  function changeMode(next: 'signin' | 'signup') {
    setMode(next);
    setStage('email');
    setError('');
    setMessage('');
    setAgeConfirmed(false);
  }

  return <Modal id="gather-sign-in" title="QPASSA · YOUR NEXT GOOD TIME" headerContent={<Brand />} onClose={onClose} className="sign-in-modal">
    <div className="sign-in-content pb-2 pt-5">
      {stage === 'start' && <label className="mb-4 flex items-start gap-3 rounded-xl border border-white/10 p-3 text-left text-sm leading-relaxed text-[#d0d0d0]"><input className="mt-1" type="checkbox" checked={ageConfirmed} onChange={event => setAgeConfirmed(event.target.checked)} /><span>I confirm that I am at least 18 years old. This is required to create a QPassa account.</span></label>}
      <h2 ref={heading} tabIndex={-1} className="text-3xl font-bold tracking-tight">{mode === 'signup' ? 'Your next good time starts here.' : mode === 'recover' ? 'Reset your password.' : mode === 'reset' ? 'Choose a new password.' : 'Good to have you here.'}</h2>
      <p className="mt-3 text-base leading-relaxed text-[#c6c6c6]">Your tickets, favorite events, and next gathering—all in one place.</p>
      {error && <p role="alert" className="mt-5 rounded-xl border border-red-400/20 bg-red-400/10 p-3 text-sm text-red-200">{error}</p>}
      {message && <p role="status" className="mt-5 rounded-xl border border-green-400/20 bg-green-400/10 p-3 text-sm text-green-200">{message}</p>}
      {stage === 'start' && <div className="mt-6 space-y-3">
        <button className="white-action w-full" disabled={loading} onClick={() => void continueWithGoogle()}><GoogleMark />{loading ? 'Connecting to Google…' : 'Continue with Google'}</button>
        <div className="flex items-center gap-4 py-2 text-sm text-[#bdbdbd]"><span className="h-px flex-1 bg-white/15" />or<span className="h-px flex-1 bg-white/15" /></div>
        <button className="secondary-action w-full" onClick={() => setStage('email')}>Continue with email</button>
        <button className="flex min-h-11 w-full items-center justify-center text-sm text-[#ccc] underline underline-offset-4" onClick={onClose}>Keep exploring as a guest</button>
      </div>}
      {stage === 'email' && <form className="mt-6 space-y-4" onSubmit={event => void submitCredentials(event)}>
        {mode === 'signup' && <label className="attendee-field"><span>Full name</span><input required minLength={2} maxLength={60} autoComplete="name" placeholder="Alex Example" value={name} onChange={event => setName(event.target.value)} /></label>}
        {mode === 'signup' && <label className="flex items-start gap-3 rounded-xl border border-white/10 p-3 text-sm leading-relaxed text-[#d0d0d0]"><input className="mt-1" type="checkbox" required checked={ageConfirmed} onChange={event => setAgeConfirmed(event.target.checked)} /><span>I confirm that I am at least 18 years old and agree to the QPassa Terms and Privacy Notice.</span></label>}
        {mode !== 'reset' && <label className="attendee-field"><span>Email address</span><input required type="email" autoComplete="email" placeholder="you@example.com" value={email} onChange={event => setEmail(event.target.value)} /></label>}
        {mode !== 'recover' && <label className="attendee-field"><span>{mode === 'reset' ? 'New password' : 'Password'}</span><input required type="password" autoComplete={mode === 'signup' || mode === 'reset' ? 'new-password' : 'current-password'} minLength={mode === 'signup' || mode === 'reset' ? 8 : undefined} value={password} onChange={event => setPassword(event.target.value)} /></label>}
        {mode === 'reset' && <label className="attendee-field"><span>Confirm new password</span><input required type="password" autoComplete="new-password" minLength={8} value={confirmPassword} onChange={event => setConfirmPassword(event.target.value)} /></label>}
        <button className="white-action w-full" type="submit" disabled={loading}>{loading ? 'Please wait…' : mode === 'signup' ? 'Create account' : mode === 'recover' ? 'Send reset link' : mode === 'reset' ? 'Update password' : 'Sign in'}</button>
        {mode === 'signin' && <button className="min-h-11 w-full text-sm text-[#ccc] underline underline-offset-4" type="button" onClick={() => { setMode('recover'); setError(''); setMessage(''); }}>Forgot password?</button>}
        <button className="secondary-action w-full" type="button" onClick={() => { setStage('start'); setError(''); setMessage(''); }}>Back to sign-in options</button>
      </form>}
      <p className="mt-6 text-center text-sm leading-relaxed text-[#bdbdbd]">{mode === 'recover' || mode === 'reset' ? 'Remember your password?' : mode === 'signup' ? 'Already have an account?' : 'New to QPassa?'}{' '}<button type="button" className="underline underline-offset-4" onClick={() => mode === 'recover' || mode === 'reset' ? changeMode('signin') : changeMode(mode === 'signup' ? 'signin' : 'signup')}>{mode === 'recover' || mode === 'reset' ? 'Sign in' : mode === 'signup' ? 'Sign in' : 'Create an account'}</button></p>
      <p className="mt-4 text-center text-sm leading-relaxed text-[#bdbdbd]">Read our <NavLink className="underline underline-offset-4" to="/terms" onClick={onClose}>Terms</NavLink> and <NavLink className="underline underline-offset-4" to="/privacy" onClick={onClose}>Privacy notice</NavLink>.</p>
    </div>
  </Modal>;
}
