export type SignInMode = 'signin' | 'signup';

export function requestSignIn(mode: SignInMode = 'signin') {
  window.dispatchEvent(new CustomEvent('qpassa:open-sign-in', { detail: { mode } }));
}
