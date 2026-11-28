import { NavLink } from 'react-router';

const premiumPaths = {
  compass: <><circle cx="12" cy="12" r="9" /><path d="m15.5 8.5-2 5-5 2 2-5 5-2Z" /></>,
  calendar: <><rect x="3" y="5" width="18" height="16" rx="5" /><path d="M7 3v4m10-4v4M3 11h18m-13 5h.01M12 16h.01M16 16h.01" /></>,
  ticket: <><path d="M4 5.5h16a1 1 0 0 1 1 1v3a2.5 2.5 0 0 0 0 5v3a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1v-3a2.5 2.5 0 0 0 0-5v-3a1 1 0 0 1 1-1Z" /><path d="M15 8v1m0 3v1m0 3v.5" /></>,
  user: <><circle cx="12" cy="8" r="3.5" /><path d="M5.5 20v-1.5a6.5 6.5 0 0 1 13 0V20" /></>,
  bookmark: <path d="M6 6a3 3 0 0 1 3-3h6a3 3 0 0 1 3 3v15l-6-4-6 4V6Z" />,
  users: <><circle cx="9" cy="8" r="3" /><path d="M3 20v-2a6 6 0 0 1 12 0v2M16 5a3 3 0 0 1 0 6m2 3a5 5 0 0 1 3 4v2" /></>,
  arrow: <path d="M5 12h14m-5-5 5 5-5 5" />,
  location: <><path d="M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 0 1 14 0Z" /><circle cx="12" cy="10" r="2.5" /></>,
  help: <><circle cx="12" cy="12" r="9" /><path d="M9.5 9a2.5 2.5 0 1 1 4 2c-1 .5-1.5 1-1.5 2m0 3h.01" /></>,
};
export function AppIcon({ name, size = 22 }: { name: keyof typeof premiumPaths; size?: number }) {
  return <svg aria-hidden="true" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.65" strokeLinecap="round" strokeLinejoin="round">{premiumPaths[name]}</svg>;
}

const destinations = [
  { to: '/profile', label: 'Profile', path: <><circle cx="12" cy="8" r="4" /><path d="M4 22v-3a8 8 0 0 1 16 0v3" /></> },
  { to: '/tickets', label: 'My tickets', path: <path d="M4 5h16v5a2 2 0 0 0 0 4v5H4v-5a2 2 0 0 0 0-4V5Zm8 3v8" /> },
  { to: '/orders', label: 'Orders', path: <><rect x="4" y="4" width="16" height="18" rx="3" /><path d="M8 2v4m8-4v4M8 11h8m-8 5h5" /></> },
  { to: '/notifications', label: 'Notifications', path: <><path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9" /><path d="M10 21h4" /></> },
  { to: '/saved', label: 'Saved events', path: <path d="M6 3h12v19l-6-4-6 4V3Z" /> },
  { to: '/help', label: 'Help', path: <><circle cx="12" cy="12" r="10" /><path d="M9 8a3 3 0 0 1 6 0c0 3-3 2-3 5m0 3v1" /></> },
];

export function AccountNavigation() {
  return <nav className="account-nav" aria-label="Your space">
    {destinations.map(({ to, label, path }) => <NavLink key={to} to={to} end={to === '/profile'}>
      <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">{path}</svg>
      <span>{label}</span>
    </NavLink>)}
  </nav>;
}

export function PageBreadcrumb({ title, back, backLabel }: { title: string; back?: string; backLabel?: string }) {
  return <nav className="mb-6 flex flex-wrap items-center gap-x-2 text-sm text-[#bdbdbd]" aria-label="Breadcrumb">
    <NavLink className="inline-flex min-h-11 items-center hover:text-white" to="/">Discover</NavLink>
    {back && back !== '/' && <><span aria-hidden="true">/</span><NavLink className="inline-flex min-h-11 items-center hover:text-white" to={back}>{backLabel}</NavLink></>}
    <span aria-hidden="true">/</span><span className="text-white" aria-current="page">{title}</span>
  </nav>;
}
