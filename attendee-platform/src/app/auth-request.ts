export type SignInMode = 'signin' | 'signup';
export type SignInAudience = 'attendee' | 'organizer';

export function requestSignIn(mode: SignInMode = 'signin', audience: SignInAudience = 'attendee') {
  window.dispatchEvent(new CustomEvent('qpassa:open-sign-in', { detail: { mode, audience } }));
}
