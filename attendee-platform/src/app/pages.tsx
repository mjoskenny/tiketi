import { useEffect, useMemo, useRef, useState } from 'react';
import { NavLink, Outlet, useLocation, useNavigate, useParams } from 'react-router';
import { Modal, readLocal } from './attendee';
import { AppIcon } from './navigation';
import { EventCalendar } from './event-calendar';
import { Brand } from './brand';
import { useAttendeeData, type AttendeeEvent, type AttendeeOrganizer } from './data';
import { useAuth } from '../../../src/context/AuthContext';
import type { SignInMode } from './auth-request';
import { SignInModal } from './sign-in';
import { requestSignIn } from './auth-request';
import { TicketQr } from './ticket-code';
import { supabase } from '../../../src/lib/supabase';
import { sendOrderTicketEmails } from '../../../src/lib/ticketEmail';
import ShareDialog from '../../../src/components/ShareDialog';
import { EVENT_CATEGORIES } from '../../../src/lib/eventCategories';
import { organizerPath } from '../../../src/lib/share';
import { Share2 } from 'lucide-react';

type IconName =
  | 'arrow'
  | 'calendar'
  | 'chevron'
  | 'filter'
  | 'grid'
  | 'list'
  | 'heart'
  | 'location'
  | 'menu'
  | 'minus'
  | 'plus'
  | 'pause'
  | 'play'
  | 'search'
  | 'sun'
  | 'moon'
  | 'user'
  | 'bars'
  | 'ticket';

export type EventItem = AttendeeEvent;

function eventSlug(title: string) {
  return title.normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'event';
}

function eventPath(event: AttendeeEvent) {
  return `/events/${eventSlug(event.title)}`;
}

function getEventCategories(events: AttendeeEvent[]) {
  const definedCategories = new Set<string>(EVENT_CATEGORIES);
  const existingCategories = [...new Set(events.map(event => event.category).filter((category): category is string => Boolean(category) && !definedCategories.has(category)))];
  return ['All', ...EVENT_CATEGORIES, ...existingCategories];
}

const iconPaths: Record<IconName, React.ReactNode> = {
  list: <><path d="M9 6h12M9 12h12M9 18h12" /><rect x="3" y="5" width="2" height="2" rx=".5" /><rect x="3" y="11" width="2" height="2" rx=".5" /><rect x="3" y="17" width="2" height="2" rx=".5" /></>,
  user: <><circle cx="12" cy="8" r="4" /><path d="M4 22v-3a8 8 0 0 1 16 0v3" /></>,
  sun: <><circle cx="12" cy="12" r="4" /><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4" /></>,
  moon: <path d="M20.985 12.486a9 9 0 1 1-9.473-9.472c.405-.022.617.463.402.807a6.5 6.5 0 0 0 8.268 8.268c.344-.215.829-.003.803.397Z" />,
  bars: <path d="M4 7h16M4 12h16M4 17h16" />,
  pause: <path d="M8 5v14M16 5v14" strokeWidth="3" />,
  play: <path d="m8 4 12 8-12 8V4Z" />,
  arrow: <path d="m15 18-6-6 6-6" />,
  calendar: (
    <>
      <path d="M8 2v4M16 2v4M3 10h18" />
      <rect x="3" y="4" width="18" height="18" rx="3" />
    </>
  ),
  chevron: <path d="m9 18 6-6-6-6" />,
  filter: <path d="M4 7h16M7 12h10M10 17h4" />,
  grid: (
    <>
      <rect x="4" y="4" width="6" height="6" rx="1" />
      <rect x="14" y="4" width="6" height="6" rx="1" />
      <rect x="4" y="14" width="6" height="6" rx="1" />
      <rect x="14" y="14" width="6" height="6" rx="1" />
    </>
  ),
  heart: <path d="M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1.1-1.1a5.5 5.5 0 0 0-7.8 7.8l1.1 1.1L12 21l7.8-7.5 1.1-1.1a5.5 5.5 0 0 0-.1-7.8Z" />,
  location: (
    <>
      <path d="M20 10c0 5-8 12-8 12S4 15 4 10a8 8 0 1 1 16 0Z" />
      <circle cx="12" cy="10" r="2.5" />
    </>
  ),
  menu: (
    <>
      <circle cx="12" cy="5" r="1" fill="currentColor" stroke="none" />
      <circle cx="12" cy="12" r="1" fill="currentColor" stroke="none" />
      <circle cx="12" cy="19" r="1" fill="currentColor" stroke="none" />
    </>
  ),
  minus: <path d="M5 12h14" />,
  plus: <path d="M12 5v14M5 12h14" />,
  search: (
    <>
      <circle cx="11" cy="11" r="7" />
      <path d="m20 20-4-4" />
    </>
  ),
  ticket: <path d="M4 5h16a2 2 0 0 1 2 2v3a2 2 0 0 0 0 4v3a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-3a2 2 0 0 0 0-4V7a2 2 0 0 1 2-2Zm8 3v8" />,
};

export const events: EventItem[] = [];
export const organizers: AttendeeOrganizer[] = [];

export function formatPrice(value: number) {
  return new Intl.NumberFormat('fr-BI', { style: 'currency', currency: 'BIF', maximumFractionDigits: 0 }).format(value);
}

const SAFE_EVENT_TEXT_TAGS = new Set(['A', 'B', 'BLOCKQUOTE', 'BR', 'DIV', 'EM', 'FONT', 'H2', 'H3', 'LI', 'OL', 'P', 'S', 'STRIKE', 'STRONG', 'U', 'UL']);
const BLOCKED_EVENT_TEXT_TAGS = new Set(['IFRAME', 'OBJECT', 'SCRIPT', 'STYLE', 'SVG', 'VIDEO', 'AUDIO']);

function sanitizeEventText(value: string) {
  if (!value) return '';
  const parsed = new DOMParser().parseFromString(value, 'text/html');
  const output = document.createElement('div');
  let remaining = 10000;
  const copyNode = (node: Node, parent: HTMLElement) => {
    if (remaining <= 0) return;
    if (node.nodeType === Node.TEXT_NODE) {
      const text = node.textContent ?? '';
      parent.append(document.createTextNode(text.slice(0, remaining)));
      remaining -= text.length;
      return;
    }
    if (!(node instanceof HTMLElement) || BLOCKED_EVENT_TEXT_TAGS.has(node.tagName)) return;
    if (!SAFE_EVENT_TEXT_TAGS.has(node.tagName)) {
      Array.from(node.childNodes).forEach(child => copyNode(child, parent));
      return;
    }
    const clean = document.createElement(node.tagName === 'FONT' ? 'span' : node.tagName.toLowerCase());
    if (node.tagName === 'FONT') {
      const family = node.getAttribute('face');
      const size = Number(node.getAttribute('size'));
      if (family && ['Arial', 'Georgia', 'monospace'].includes(family)) clean.style.fontFamily = family;
      if (Number.isInteger(size) && size >= 1 && size <= 7) clean.style.fontSize = `${[10, 12, 14, 18, 24, 32, 48][size - 1]}px`;
    }
    if (node.tagName === 'A') {
      const href = node.getAttribute('href') ?? '';
      if (/^(https?:|mailto:)/i.test(href)) {
        clean.setAttribute('href', href);
        clean.setAttribute('target', '_blank');
        clean.setAttribute('rel', 'noopener noreferrer');
      }
    }
    Array.from(node.childNodes).forEach(child => copyNode(child, clean));
    parent.append(clean);
  };
  Array.from(parsed.body.childNodes).forEach(node => copyNode(node, output));
  return output.innerHTML;
}

function EventRichTextContent({ value, className = '' }: { value: string; className?: string }) {
  const safeHtml = sanitizeEventText(value);
  return safeHtml ? <div className={className} dangerouslySetInnerHTML={{ __html: safeHtml }} /> : null;
}

function eventPrice(event: EventItem) {
  const availableTiers = event.ticketTiers.filter(tier => !ticketInventory(tier).expired && ticketInventory(tier).availablePackages > 0);
  if (!availableTiers.length) return event.ticketTiers.length ? 'Sold out' : 'Unavailable';
  const startingPrice = Math.min(...availableTiers.map(tier => Number(tier.price)));
  return startingPrice === 0 ? 'Free' : formatPrice(startingPrice);
}

function localToday() {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
}

function eventDateLabel(value: string) {
  const date = new Date(`${value}T12:00:00`);
  return Number.isNaN(date.getTime()) ? value : new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric', year: 'numeric' }).format(date);
}

function eventTimeLabel(value: string, date: string) {
  if (!value) return '';
  const time = new Date(`${date}T${value.slice(0, 5)}:00`);
  return Number.isNaN(time.getTime()) ? value.slice(0, 5) : new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }).format(time);
}

function eventScheduleLabel(event: EventItem) {
  return `${eventDateLabel(event.startDate)}${event.time ? ` · ${eventTimeLabel(event.time, event.startDate)}` : ''}`;
}

function ticketInventory(tier: EventItem['ticketTiers'][number]) {
  const groupSize = Math.max(1, Number(tier.group_size ?? 1));
  const remaining = Math.max(0, Number(tier.quantity) - Number(tier.sold));
  return {
    groupSize,
    remaining,
    availablePackages: Math.floor(remaining / groupSize),
    expired: Boolean(tier.expires_at && tier.expires_at < localToday()),
  };
}

function Icon({ name, size = 18 }: { name: IconName; size?: number }) {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {iconPaths[name]}
    </svg>
  );
}

function OrganizerAvatar({ color, image, name }: { color: string; image?: string | null; name?: string }) {
  const [imageFailed, setImageFailed] = useState(false);
  useEffect(() => setImageFailed(false), [image]);
  const initials = name?.trim().split(/\s+/).slice(0, 2).map(part => part[0]).join('') || 'Q';
  const hasImage = Boolean(image && !imageFailed);
  return (
    <div className={`avatar organizer-avatar ${hasImage ? 'has-image' : 'is-placeholder'}`} role={name ? 'img' : undefined} aria-label={name ? `${name} logo` : undefined} style={{ backgroundColor: color }}>
      {hasImage ? <img src={image!} alt="" onError={() => setImageFailed(true)} /> : <span aria-hidden="true">{initials}</span>}
    </div>
  );
}

function OrganizerCard({ organizer, following, onToggle, linkName = false, className = '', organizers = [] }: {
  organizer: AttendeeOrganizer;
  following: boolean;
  onToggle: () => void;
  linkName?: boolean;
  className?: string;
  organizers?: AttendeeOrganizer[];
}) {
  return <article className={`organizer-mini${className ? ` ${className}` : ''}`}>
    <OrganizerAvatar color={organizer.color} image={organizer.logo} name={organizer.name} />
    <div className="organizer-mini-copy">
      <strong>{linkName ? <NavLink to={organizerPath(organizer, organizers)}>{organizer.name}</NavLink> : organizer.name}</strong>
      <span>{organizer.events}</span>
    </div>
    <button className={following ? 'following' : ''} aria-pressed={following} onClick={onToggle}>
      {following ? 'Following' : 'Follow'}
    </button>
  </article>;
}

function EventImage({ event }: { event: EventItem }) {
  return (
    <>
      <div className="event-tint" style={{ background: event.tint }} />
      {event.image && <img
        src={event.image}
        alt={`Crowd at ${event.title}`}
        onError={imageEvent => { imageEvent.currentTarget.style.visibility = 'hidden'; }}
        style={{ objectPosition: event.imagePosition }}
      />}
    </>
  );
}

function isPastEvent(event: EventItem) {
  if (!event.startDate) return false;
  const endDate = event.endDate || event.startDate;
  const endTime = event.endTime || event.time || '23:59';
  const endsAt = new Date(`${endDate}T${endTime.slice(0, 5)}:00`);
  return !Number.isNaN(endsAt.getTime()) && endsAt.getTime() < Date.now();
}

function eventDateHeading(value: string) {
  if (!value || value === 'undated') return 'Date not set';
  const date = new Date(`${value}T12:00:00`);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat(undefined, { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' }).format(date);
}

export function EventCard({ event, favorite, onFavorite, onOpen, variant = 'grid' }: { event: EventItem; favorite: boolean; onFavorite: () => void; onOpen: () => void; variant?: 'grid' | 'list' }) {
  const past = isPastEvent(event);
  if (variant === 'list') return <article className={`event-list-card${past ? ' is-past-event' : ''}`}>
    <div className="event-list-artwork"><EventImage event={event} /></div>
    <NavLink className="event-card-link-overlay" to={eventPath(event)} aria-label={`View ${event.title}`} />
    <div className="event-list-info">{past && <span className="event-past-badge">Past</span>}<h3>{event.title}</h3><p>{event.date} · {event.time}</p><p className="event-list-location"><Icon name="location" size={16} />{event.location}</p><p className="event-list-organizer">By {event.organizer}</p></div>
    <div className="event-list-actions"><div className="event-list-price"><strong>{eventPrice(event)}</strong></div><button className="ticket-button" aria-label={`Get tickets for ${event.title}`} disabled={past} onClick={onOpen}>Get tickets</button></div>
  </article>;
  return <article className={`event-card${past ? ' is-past-event' : ''}`}>
    <EventImage event={event} /><div className="event-shade" />
    <div className="date-badge"><strong>{event.day}</strong><span>{event.month}</span></div>
    {past && <span className="event-past-badge event-card-past-badge">Past</span>}
    <NavLink className="event-card-link-overlay" to={eventPath(event)} aria-label={`View ${event.title}`} />
    <button className={favorite ? 'heart-button liked' : 'heart-button'} aria-label={`${favorite ? 'Unsave' : 'Save'} ${event.title}`} aria-pressed={favorite} onClick={onFavorite}><Icon name="heart" size={18} /></button>
    <div className="event-copy"><span>{event.date} · {event.time}</span><h3>{event.title}</h3><p><Icon name="location" size={14} />{event.location}</p></div>
    <div className="event-bottom-bar"><div><Icon name="ticket" size={18} /><span><small>FROM</small><strong>{eventPrice(event)}</strong></span></div><button className="ticket-button" aria-label={`Get tickets for ${event.title}`} disabled={past} onClick={onOpen}>Get tickets</button></div>
  </article>;
}

function NearbySlides({ items, favorites, onFavorite, onOpen }: {
  items: EventItem[];
  favorites: string[];
  onFavorite: (id: string) => void;
  onOpen: (id: string) => void;
}) {
  const [active, setActive] = useState(0);
  const [playing, setPlaying] = useState(() => !window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  const [hovered, setHovered] = useState(false);
  const touch = useRef<{ x: number; y: number } | null>(null);
  const multiple = items.length > 1;
  const slideCount = Math.max(items.length, 1);
  const move = (direction: number) => {
    setPlaying(false);
    setActive(index => (index + direction + items.length) % items.length);
  };
  useEffect(() => {
    const media = window.matchMedia('(prefers-reduced-motion: reduce)');
    const onChange = () => { if (media.matches) setPlaying(false); };
    media.addEventListener('change', onChange);
    return () => media.removeEventListener('change', onChange);
  }, []);
  useEffect(() => {
    if (!playing || hovered || !multiple) return;
    const timer = window.setInterval(() => {
      if (!document.hidden) setActive(index => (index + 1) % items.length);
    }, 5500);
    return () => window.clearInterval(timer);
  }, [playing, hovered, multiple, items.length]);
  return <div className="nearby-slides" role="region" aria-roledescription="carousel" aria-label="Events near you"
    onMouseEnter={() => setHovered(true)} onMouseLeave={() => setHovered(false)}
    onFocusCapture={e => { if (!(e.target as HTMLElement).closest('[data-playback]')) setPlaying(false); }}
    onKeyDown={e => { if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); move(e.key === 'ArrowRight' ? 1 : -1); } }}>
    <div className="nearby-viewport"
      onTouchStart={e => { touch.current = { x: e.touches[0].clientX, y: e.touches[0].clientY }; setPlaying(false); }}
      onTouchEnd={e => {
        if (!touch.current) return;
        const dx = touch.current.x - e.changedTouches[0].clientX;
        const dy = touch.current.y - e.changedTouches[0].clientY;
        if (Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(dy)) move(dx > 0 ? 1 : -1);
        touch.current = null;
      }} onTouchCancel={() => { touch.current = null; }}>
      <div className="nearby-track" style={{ width: `${slideCount * 100}%`, transform: `translate3d(-${active * 100 / slideCount}%, 0, 0)` }}>
        {items.map((event, index) => <div className="nearby-slide" key={event.id} style={{ flex: `0 0 ${100 / slideCount}%` }} role="group" aria-roledescription="slide" aria-label={`${index + 1} of ${items.length}: ${event.title}`} inert={active !== index}>
          <EventCard event={event} favorite={favorites.includes(event.id)} onFavorite={() => onFavorite(event.id)} onOpen={() => onOpen(event.id)} />
        </div>)}
      </div>
    </div>
    {multiple && <div className="nearby-controls">
      <span className="nearby-count" aria-live={playing ? 'off' : 'polite'}><strong>{String(active + 1).padStart(2, '0')}</strong> / {String(items.length).padStart(2, '0')}</span>
      <div className="nearby-dots" aria-label="Choose event">{items.map((event, index) => <button type="button" key={event.id} aria-label={`Show ${event.title}`} aria-current={active === index ? 'true' : undefined} onClick={() => { setPlaying(false); setActive(index); }}><span /></button>)}</div>
      <div className="nearby-arrows"><button type="button" className="icon-button" data-playback aria-label={playing ? 'Pause slideshow' : 'Play slideshow'} onClick={() => setPlaying(current => !current)}><Icon name={playing ? 'pause' : 'play'} size={16} /></button><button type="button" className="icon-button" aria-label="Previous event" onClick={() => move(-1)}><Icon name="arrow" /></button><button type="button" className="icon-button" aria-label="Next event" onClick={() => move(1)}><Icon name="chevron" /></button></div>
    </div>}
  </div>;
}

function DiscoverScreen({
  nearbyEvents,
  topOrganizers,
  eventCount,
  userName,
  loading,
  error,
  categories,
  category,
  setCategory,
  search,
  setSearch,
  favorites,
  toggleFavorite,
  openDetail,
  openOrganizers,
  followedOrganizerIds,
  toggleFollow,
  resultCount,
}: {
  nearbyEvents: EventItem[];
  topOrganizers: AttendeeOrganizer[];
  eventCount: number;
  userName: string;
  loading: boolean;
  error: string;
  categories: string[];
  category: string;
  setCategory: (category: string) => void;
  search: string;
  setSearch: (search: string) => void;
  favorites: string[];
  toggleFavorite: (id: string) => void;
  openDetail: (id: string) => void;
  openOrganizers: () => void;
  followedOrganizerIds: string[];
  toggleFollow: (organizerId: string) => void;
  resultCount: number;
}) {
  return (
    <section className="screen discover-screen" aria-label="Discover events">
      <header className="profile-row">
        <div className="profile-copy">
          <div>
            <strong>Hello, {userName.split(' ')[0] || 'there'}</strong>
            <span>{eventCount} published events on QPassa</span>
          </div>
        </div>
      </header>

      <label className="search-box">
        <Icon name="search" size={16} />
        <input
          aria-label="Search events"
          placeholder="Search events or venues..."
          value={search}
          onChange={(event) => setSearch(event.target.value)}
        />
      </label>

      <div className="chips" aria-label="Event categories">
        {categories.map((item) => (
          <button className={category === item ? 'chip active' : 'chip'} aria-pressed={category === item} onClick={() => setCategory(item)} key={item}>
            {item}
          </button>
        ))}
      </div>

      <div className="section-heading">
        <h2>{search ? 'Search result' : 'Events near you'}</h2>
        <span className="result-count">{resultCount} {resultCount === 1 ? 'event' : 'events'}</span>
      </div>

      {error ? <p role="alert" className="event-card flex items-center justify-center p-8 text-center">{error}</p> : loading ? <p role="status" className="event-card flex items-center justify-center p-8 text-center">Loading published events…</p> : resultCount ? <NearbySlides key={nearbyEvents.map(event => event.id).join(',')} items={nearbyEvents} favorites={favorites} onFavorite={toggleFavorite} onOpen={openDetail} /> : <div className="event-card flex flex-col items-center justify-center p-8 text-center"><h3 className="text-2xl font-bold">No upcoming events found</h3><p className="mt-3 text-sm text-[#ccc]">Try another search or category.</p><button className="ticket-button mt-6" onClick={() => { setSearch(''); setCategory('All'); }}>Clear filters</button></div>}

      <div className="section-heading compact">
        <h2>Top organizers</h2>
        <button onClick={openOrganizers}>See all</button>
      </div>
      <div className="discover-organizer-list">
        {topOrganizers.length
          ? topOrganizers.map(organizer => <OrganizerCard
            key={organizer.id}
            organizer={organizer}
            following={followedOrganizerIds.includes(organizer.id)}
            onToggle={() => toggleFollow(organizer.id)}
          />)
          : <div className="organizer-mini"><p className="text-sm text-[#bdbdbd]">No published organizers yet.</p></div>}
      </div>
    </section>
  );
}

function DetailScreen({
  event,
  isPast,
  isFavorite,
  toggleFavorite,
  onBack,
  onCheckout,
}: {
  event: EventItem;
  isPast: boolean;
  isFavorite: boolean;
  toggleFavorite: () => void;
  onBack: () => void;
  onCheckout: (ticketTierId?: string) => void;
}) {
  const [tab, setTab] = useState('Details');
  const [shareOpen, setShareOpen] = useState(false);

  const liveTabCopy: Record<string, string> = {
    Details: event.description || 'The organiser has not added an event description yet.',
    Venue: event.location || 'Venue details are not available yet.',
  };
  const hasCoordinates = Number.isFinite(event.venueLatitude) && Number.isFinite(event.venueLongitude);
  const address = event.address?.trim();
  const mapQuery = hasCoordinates
    ? `${event.venueLatitude},${event.venueLongitude}`
    : address || event.location;
  const mapUrl = `https://maps.google.com/maps?q=${encodeURIComponent(mapQuery)}&output=embed`;
  const directionsUrl = `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(mapQuery)}`;
  const shareUrl = new URL(eventPath(event), window.location.origin).toString();

  return (
    <section className="screen detail-screen" aria-label={`${event.title} details`}>
      <header className="detail-header">
        <button className="icon-button" aria-label="Go back" onClick={onBack}><Icon name="arrow" /></button>
        <h1>Event details</h1>
        <button type="button" className="icon-button detail-share-button" aria-label={`Share ${event.title}`} title="Share event" onClick={() => setShareOpen(true)}><Share2 size={17} strokeWidth={1.8} /></button>
      </header>
      <ShareDialog open={shareOpen} title={event.title} url={shareUrl} description="Share this event with friends." onClose={() => setShareOpen(false)} />

      <div className="detail-cover-column">
        <div className="detail-hero">
          <EventImage event={event} />
          <div className="date-badge"><strong>{event.day}</strong><span>{event.month}</span></div>
          {isPast && <span className="event-past-badge detail-past-badge">Past</span>}
        </div>
        {event.tags?.length ? <div className="detail-event-tags" aria-label="Event tags">{event.tags.filter(tag => tag.trim()).map((tag, index) => <span key={`${tag}-${index}`}>{tag}</span>)}</div> : null}
      </div>

      <div className="event-title-row">
        <div className="title-copy">
          <span>{event.category.toUpperCase()}</span>
          <div className="event-name-row">
            <h1>{event.title}</h1>
            <button className={isFavorite ? 'heart-button liked' : 'heart-button'} aria-label="Favorite event" aria-pressed={isFavorite} onClick={toggleFavorite}><Icon name="heart" size={18} /></button>
          </div>
          <div className="event-organizer-profile">
            <OrganizerAvatar color="#ef8b38" image={event.organizerLogo} name={event.organizer} />
            <div><span>Presented by</span><p><NavLink className="underline underline-offset-4" to={organizerPath({ id: event.organizerId, name: event.organizer })}>{event.organizer}</NavLink></p></div>
          </div>
        </div>
      </div>

      <div className="fact-grid">
        <div><Icon name="calendar" /><span><small>DATE & TIME</small><strong>{eventScheduleLabel(event)}</strong></span></div>
        <div><Icon name="location" /><span><small>VENUE</small><strong>{event.location}</strong></span></div>
      </div>

      <nav className="detail-tabs" aria-label="Event information">
        {[...Object.keys(liveTabCopy), 'Policies'].map((item) => (
          <button className={tab === item ? 'active' : ''} aria-pressed={tab === item} onClick={() => setTab(item)} key={item}>{item}</button>
        ))}
      </nav>

      <div className="tab-content">
        {tab === 'Policies' ? <div className="event-policy-list" aria-label="Event policies">
          <article><strong>Refund policy</strong><EventRichTextContent className="event-policy-copy" value={event.refundPolicy || 'The organiser has not provided a refund policy.'} /></article>
          <article><strong>Entry requirements</strong><EventRichTextContent className="event-policy-copy" value={event.entryPolicy || 'The organiser has not provided entry requirements.'} /></article>
          <article><strong>Terms & conditions</strong><EventRichTextContent className="event-policy-copy" value={event.termsAndConditions || 'The organiser has not provided event terms and conditions.'} /></article>
        </div> : <>
          <strong>{tab === 'Details' ? 'About this event' : tab}</strong>
          {tab === 'Details' ? <EventRichTextContent value={liveTabCopy[tab]} className="event-description-content" /> : <p>{liveTabCopy[tab]}</p>}
        </>}
        {tab === 'Venue' && mapQuery && <>
          <div className="venue-map mt-5"><iframe title={`Map showing ${event.location}`} src={mapUrl} loading="lazy" referrerPolicy="no-referrer-when-downgrade" /></div>
          <a className="secondary-action mt-4 w-fit" href={directionsUrl} target="_blank" rel="noreferrer">Open directions ↗</a>
        </>}
      </div>

      <div className="detail-ticket-banner">
        <div className="detail-ticket-price"><span>Starting from</span><strong>{eventPrice(event)}{event.ticketTiers.length > 0 && <small> / ticket option</small>}</strong></div>
        <button className="book-button" disabled={isPast} aria-label={isPast ? `Tickets unavailable for past event ${event.title}` : `Get tickets for ${event.title}`} onClick={() => onCheckout()}><span>{isPast ? 'Event ended' : 'Get tickets'}</span><span className="ticket-arrow"><Icon name="chevron" size={18} /></span></button>
      </div>
    </section>
  );
}

function OrganizersScreen({
  organizers,
  onBack,
  followed,
  toggleFollow,
}: {
  organizers: AttendeeOrganizer[];
  onBack: () => void;
  followed: string[];
  toggleFollow: (organizerId: string) => void;
}) {
  const [filter, setFilter] = useState(false);
  const visibleOrganizers = filter
    ? organizers.filter(organizer => followed.includes(organizer.id))
    : organizers;

  return (
    <section className="screen organizers-screen" aria-label="Top event organizers">
      <header className="list-header">
        <button className="icon-button" aria-label="Go back" onClick={onBack}><Icon name="arrow" /></button>
        <h1>Top organizers</h1>
        <button className={filter ? 'icon-button active-filter' : 'icon-button'} aria-label={filter ? 'Show all organizers' : 'Show followed organizers only'} aria-pressed={filter} onClick={() => setFilter(!filter)}>
          <Icon name="filter" />
        </button>
      </header>

      <div className="organizer-list">
        {!visibleOrganizers.length && <div className="py-8"><p className="text-base text-[#ccc]">You haven’t followed any organizers yet.</p><button className="white-action mt-5" onClick={() => setFilter(false)}>Browse all organizers</button></div>}
        {visibleOrganizers.map(organizer => {
          const isFollowing = followed.includes(organizer.id);
          return (
            <OrganizerCard
              key={organizer.id}
              organizer={organizer}
              organizers={organizers}
              following={isFollowing}
              onToggle={() => toggleFollow(organizer.id)}
              linkName
              className="organizer-directory-card"
            />
          );
        })}
      </div>
    </section>
  );
}

function PageFrame({ children }: { children: React.ReactNode }) {
  return (
    <main className="website-page">
      <div className="ambient ambient-one" />
      <div className="ambient ambient-two" />
      <div className="showcase">
        <div className="panel visible">{children}</div>
      </div>
    </main>
  );
}

export function SiteLayout() {
  const { pathname } = useLocation();
  const { user, profile } = useAuth();
  const recoveryFlow = new URLSearchParams(window.location.search).get('passwordRecovery') === 'true';
  const [menuOpen, setMenuOpen] = useState(false);
  const [signInOpen, setSignInOpen] = useState(() => new URLSearchParams(window.location.search).get('openSignIn') === 'organizer' || new URLSearchParams(window.location.search).get('passwordRecovery') === 'true');
  const [signInMode, setSignInMode] = useState<SignInMode>('signin');
  const [signInAudience, setSignInAudience] = useState<'attendee' | 'organizer'>(() => new URLSearchParams(window.location.search).get('openSignIn') === 'organizer' ? 'organizer' : 'attendee');
  const [sessionNotice, setSessionNotice] = useState('');
  const [scrolled, setScrolled] = useState(() => window.scrollY > 16);
  const [lightMode, setLightMode] = useState(() => {
    try { return localStorage.getItem('gather-theme') === 'light'; } catch { return false; }
  });
  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 16);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);
  useEffect(() => {
    const handleSignInRequest = (event: Event) => {
      const mode = (event as CustomEvent<{ mode?: SignInMode }>).detail?.mode;
      setSignInMode(mode === 'signup' ? 'signup' : 'signin');
      setSignInAudience('attendee');
      setSignInOpen(true);
      setMenuOpen(false);
    };
    window.addEventListener('qpassa:open-sign-in', handleSignInRequest);
    return () => window.removeEventListener('qpassa:open-sign-in', handleSignInRequest);
  }, []);
  useEffect(() => {
    if (new URLSearchParams(window.location.search).get('openSignIn') !== 'organizer') return;
    window.history.replaceState({}, '', `${window.location.pathname}${window.location.hash}`);
  }, []);
  useEffect(() => { document.title = 'QPassa — Good times, together.'; }, []);
  const isEventPage = pathname.startsWith('/events/');
  useEffect(() => { window.scrollTo(0, 0); setMenuOpen(false); setSessionNotice(''); }, [pathname]);
  function closeSignIn() {
    setSignInOpen(false);
    const url = new URL(window.location.href);
    if (url.searchParams.has('passwordRecovery')) {
      url.searchParams.delete('passwordRecovery');
      window.history.replaceState({}, '', `${url.pathname}${url.search}${url.hash}`);
    }
  }
  function openSignIn(mode: 'signin' | 'signup' = 'signin') {
    setSignInMode(mode);
    setSignInAudience('attendee');
    setSignInOpen(true);
    setMenuOpen(false);
  }
  function switchToOrganizer() {
    setMenuOpen(false);
    window.location.assign('/organizer');
  }
  async function signOut() {
    const { error } = await supabase.auth.signOut();
    setMenuOpen(false);
    setSessionNotice(error ? error.message : 'You have signed out.');
  }
  function toggleTheme() {
    setLightMode(current => {
      const next = !current;
      try { localStorage.setItem('gather-theme', next ? 'light' : 'dark'); } catch { /* Keep the theme for this visit. */ }
      return next;
    });
  }
  const menuGroups = [
    { title: 'Explore', links: [['/', 'Discover', 'search'], ['/events', 'All events', 'ticket'], ['/organizers', 'Organizers', 'grid']] },
    { title: 'Your space', links: [['/tickets', 'My tickets', 'ticket'], ['/orders', 'Orders', 'calendar'], ['/saved', 'Saved events', 'heart'], ['/profile', 'Profile & preferences', 'user']] },
    { title: 'Support', links: [['/help', 'Help & FAQs', 'search'], ['/contact', 'Contact & feedback', 'menu'], ['/about', 'About QPassa', 'grid']] },
  ] as const;
  return (
    <div className={`site-root ${isEventPage ? 'is-event-page' : ''} ${scrolled ? 'has-scrolled' : ''} ${lightMode ? 'light-mode' : ''}`}>
      <header className="site-header">
        <NavLink className="site-brand reference-wordmark" to="/" aria-label="QPassa home"><Brand /></NavLink>
        <nav aria-label="Primary navigation">
          <NavLink to="/" end>Discover</NavLink>
          <NavLink to="/events">Calendar</NavLink>
          <NavLink to="/organizers">Organizers</NavLink>
          <NavLink to="/tickets">My tickets</NavLink>
          <NavLink to="/about">About Us</NavLink>
        </nav>
        <div className="header-tools">
          <button className="create-event-button" onClick={switchToOrganizer}><Icon name="plus" size={18} /><span>Create event</span></button>
          <button className="navbar-icon-control" aria-label={`Switch to ${lightMode ? 'dark' : 'light'} mode`} aria-pressed={lightMode} onClick={toggleTheme}><Icon name={lightMode ? 'sun' : 'moon'} size={20} /></button>
          {user ? <button className="navbar-login" aria-label="Open account menu" aria-expanded={menuOpen} aria-controls="gather-app-menu" aria-haspopup="dialog" onClick={() => setMenuOpen(true)}>{profile?.full_name || user.email}<span className="nav-caret"><Icon name="chevron" size={12} /></span></button> : <button className="white-action header-sign-in" onClick={() => openSignIn()}>Sign in</button>}
        </div>
      </header>
      <header className="mobile-site-nav">
        <NavLink className="site-brand reference-wordmark" to="/" aria-label="QPassa home"><Brand /></NavLink>
        <div className="flex items-center gap-2">
          <button className="navbar-icon-control" aria-label={`Switch to ${lightMode ? 'dark' : 'light'} mode`} aria-pressed={lightMode} onClick={toggleTheme}><Icon name={lightMode ? 'sun' : 'moon'} size={24} /></button>
          <button className="app-menu-trigger" aria-label="Open app menu" aria-expanded={menuOpen} aria-controls="gather-app-menu" aria-haspopup="dialog" onClick={() => setMenuOpen(true)}><Icon name="bars" size={24} /><span>Menu</span></button>
        </div>
      </header>
      {menuOpen && <Modal id="gather-app-menu" title="QPASSA · APP MENU" headerContent={<Brand />} onClose={() => setMenuOpen(false)} className="navigation-modal">
        <div className="app-menu-account mt-4 rounded-2xl bg-[#292929] p-4">
          <strong className="block">{user ? profile?.full_name || user.email : 'Make room for good times.'}</strong>
          <p className="mt-1 break-all text-sm text-[#bdbdbd]">{user ? user.email : 'Sign in to sync your profile, favorites, orders, and tickets.'}</p>
          {user ? <button className="secondary-action mt-4 w-full" onClick={() => void signOut()}>Sign out</button> : <div className="mt-4 grid grid-cols-2 gap-3"><button className="white-action" onClick={() => openSignIn()}>Log in</button><button className="secondary-action" onClick={() => openSignIn('signup')}>Sign up</button></div>}
        </div>
        <nav className="app-menu-navigation mt-6 space-y-5" aria-label="App navigation">{menuGroups.map(group => <section key={group.title}>
          <h2 className="mb-2 px-3 text-sm font-semibold text-[#bdbdbd]">{group.title}</h2>
          <div className="space-y-1">{group.links.map(([to, label, icon]) => <NavLink className="menu-link" key={to} to={to} end={to === '/'} onClick={() => setMenuOpen(false)}><Icon name={icon} size={20} /><span>{label}</span><Icon name="chevron" size={16} /></NavLink>)}</div>
        </section>)}</nav>
        <div className="app-menu-legal mt-6 flex gap-5 border-t border-white/10 pt-3 text-sm text-[#bdbdbd]"><NavLink className="inline-flex min-h-11 items-center" to="/privacy">Privacy</NavLink><NavLink className="inline-flex min-h-11 items-center" to="/terms">Terms</NavLink></div>
        <button type="button" className="app-menu-organizer secondary-action mt-5 w-full" onClick={switchToOrganizer}>Switch to organiser</button>
      </Modal>}
      {signInOpen && <SignInModal intent={signInMode} audience={signInAudience} initialRecovery={recoveryFlow} onClose={closeSignIn} />}
      {sessionNotice && <div className="session-notice" role="status"><span>{sessionNotice}</span><button className="grid size-11 shrink-0 place-items-center rounded-full hover:bg-black/10" aria-label="Dismiss session message" onClick={() => setSessionNotice('')}>×</button></div>}
      <Outlet />
      <footer className="site-footer">
        <p>© {new Date().getFullYear()} QPassa <span aria-hidden="true">·</span> Good times, together.</p>
        <nav className="flex-wrap" aria-label="Footer"><NavLink to="/about">About</NavLink><NavLink to="/help">Help</NavLink><NavLink to="/contact">Contact</NavLink><NavLink to="/privacy">Privacy</NavLink><NavLink to="/terms">Terms</NavLink></nav>
      </footer>
      {!isEventPage && <nav className="pill-bottom-nav" aria-label="Main navigation">
        {([
          ['/', 'Discover', 'compass'],
          ['/events', 'Events', 'calendar'],
          ['/tickets', 'My tickets', 'ticket'],
          ['/profile', 'Profile', 'user'],
        ] as const).map(([to, label, icon]) => <NavLink key={label} to={to} end={to === '/'} aria-label={label}><AppIcon name={icon} size={23} /><span>{label}</span></NavLink>)}
      </nav>}
    </div>
  );
}

export function DiscoverPage() {
  const [category, setCategory] = useState('All');
  const [search, setSearch] = useState('');
  const navigate = useNavigate();
  const data = useAttendeeData();
  const { user, profile } = useAuth();
  const categories = getEventCategories(data.events);

  const filteredEvents = useMemo(() => {
    const query = search.trim().toLowerCase();
    return data.events.filter((event) => {
      const categoryMatch = category === 'All' || event.category === category;
      const searchMatch = !query || `${event.title} ${event.location} ${event.organizer}`.toLowerCase().includes(query);
      return categoryMatch && searchMatch;
    });
  }, [category, search, data.events]);
  const upcomingEvents = filteredEvents.filter(event => !isPastEvent(event));
  const pastEvents = filteredEvents.filter(isPastEvent).sort((a, b) => b.startDate.localeCompare(a.startDate));

  return (
    <PageFrame>
      <DiscoverScreen
        nearbyEvents={upcomingEvents}
        topOrganizers={data.organizers.slice(0, 5)}
        eventCount={data.events.length}
        userName={profile?.full_name || user?.email || 'there'}
        loading={data.loading}
        error={data.error}
        categories={categories}
        category={category}
        setCategory={setCategory}
        search={search}
        setSearch={setSearch}
        favorites={data.favoriteEventIds}
        toggleFavorite={id => { void data.toggleFavorite(id); }}
        openDetail={id => { const selected = upcomingEvents.find(event => event.id === id); navigate(selected ? eventPath(selected) : `/events/${encodeURIComponent(id)}`); }}
        openOrganizers={() => navigate('/organizers')}
        followedOrganizerIds={data.followedOrganizerIds}
        toggleFollow={id => { void data.toggleFollow(id); }}
        resultCount={upcomingEvents.length}
      />
      {(upcomingEvents.length > 1 || pastEvents.length > 0) && <section className="event-collection" aria-labelledby="more-events-title">
        <div className="section-heading collection-heading"><h2 id="more-events-title">{upcomingEvents.length ? 'Upcoming events' : 'Past events'}</h2><span className="result-count">{upcomingEvents.length} upcoming</span></div>
        {upcomingEvents.length > 0 && <div className="grid gap-6 md:grid-cols-2 xl:grid-cols-3">
          {upcomingEvents.map(event => <EventCard key={event.id} event={event} favorite={data.favoriteEventIds.includes(event.id)} onFavorite={() => { void data.toggleFavorite(event.id); }} onOpen={() => navigate(eventPath(event))} />)}
        </div>}
        {pastEvents.length > 0 && <section className="past-events-section" aria-labelledby="past-events-title">
          <div className="section-heading collection-heading"><h2 id="past-events-title">Past events</h2><span className="result-count">{pastEvents.length} past</span></div>
          <div className="grid gap-6 md:grid-cols-2 xl:grid-cols-3">
            {pastEvents.map(event => <EventCard key={event.id} event={event} favorite={data.favoriteEventIds.includes(event.id)} onFavorite={() => { void data.toggleFavorite(event.id); }} onOpen={() => navigate(eventPath(event))} />)}
          </div>
        </section>}
      </section>}
    </PageFrame>
  );
}

export function EventsPage() {
  const data = useAttendeeData();
  const upcomingEvents = useMemo(() => data.events.filter(event => !isPastEvent(event)), [data.events]);
  const categories = getEventCategories(upcomingEvents);
  const [category, setCategory] = useState('All');
  const [search, setSearch] = useState('');
  const [selectedDate, setSelectedDate] = useState('');
  const [filtersOpen, setFiltersOpen] = useState(() => window.matchMedia('(min-width: 981px)').matches);
  useEffect(() => {
    const media = window.matchMedia('(min-width: 981px)');
    const update = () => setFiltersOpen(media.matches);
    media.addEventListener('change', update);
    return () => media.removeEventListener('change', update);
  }, []);
  const [maxPrice, setMaxPrice] = useState('any');
  const [venue, setVenue] = useState('any');
  const [timeOfDay, setTimeOfDay] = useState('any');
  const [savedOnly, setSavedOnly] = useState(false);
  const [sort, setSort] = useState('date');
  const [view, setView] = useState<'grid' | 'list'>(() => readLocal<string>('qpassa-event-view-v2', 'list') === 'grid' ? 'grid' : 'list');
  useEffect(() => { try { localStorage.setItem('qpassa-event-view-v2', view); } catch { /* Keep the layout preference for this visit. */ } }, [view]);
  const searchRef = useRef<HTMLInputElement>(null);
  const navigate = useNavigate();
  const matchingEvents = useMemo(() => {
    const query = search.trim().toLowerCase();
    return upcomingEvents.filter(event => {
      const categoryMatch = category === 'All' || event.category === category;
      const searchMatch = !query || `${event.title} ${event.location} ${event.organizer}`.toLowerCase().includes(query);
      const evening = Number(event.time.slice(0, 2)) >= 17;
      return categoryMatch && searchMatch
        && (maxPrice === 'any' || event.price <= Number(maxPrice))
        && (venue === 'any' || event.location === venue)
        && (timeOfDay === 'any' || (timeOfDay === 'evening' ? evening : !evening))
        && (!savedOnly || data.favoriteEventIds.includes(event.id));
    });
  }, [category, search, maxPrice, venue, timeOfDay, savedOnly, upcomingEvents, data.favoriteEventIds]);
  const filteredEvents = useMemo(() => matchingEvents
    .filter(event => !selectedDate || event.startDate === selectedDate)
    .sort((a, b) => sort === 'price-up' ? a.price - b.price : sort === 'price-down' ? b.price - a.price : sort === 'name' ? a.title.localeCompare(b.title) : (a.startDate || '').localeCompare(b.startDate || '')),
  [matchingEvents, selectedDate, sort]);
  const eventGroups = useMemo(() => {
    const groups = new Map<string, AttendeeEvent[]>();
    for (const event of filteredEvents) {
      const key = event.startDate || 'undated';
      groups.set(key, [...(groups.get(key) ?? []), event]);
    }
    return [...groups.entries()];
  }, [filteredEvents]);
  const extraFilterCount = [maxPrice !== 'any', venue !== 'any', timeOfDay !== 'any', savedOnly].filter(Boolean).length;
  const hasFilters = !!(search || category !== 'All' || selectedDate || extraFilterCount);
  function clearFilters() { setSearch(''); setCategory('All'); setSelectedDate(''); setMaxPrice('any'); setVenue('any'); setTimeOfDay('any'); setSavedOnly(false); setSort('date'); }

  return <PageFrame>
    <section className="screen events-screen" aria-labelledby="events-page-title">
      <header className="list-header page-list-header">
        <button className="icon-button" aria-label="Back to Discover" onClick={() => navigate('/')}><Icon name="arrow" /></button>
        <h1 id="events-page-title">Upcoming events</h1>
        <button className="icon-button" aria-label="Search events" onClick={() => searchRef.current?.focus()}><Icon name="search" /></button>
      </header>
      <p className="page-header-copy">Music, food, art, and the people who make a city feel alive.</p>
      <div className="events-search-row">
        <label className="search-box">
          <Icon name="search" size={16} />
          <input ref={searchRef} aria-label="Search all events" placeholder="Search events, venues, or organizers..." value={search} onChange={event => setSearch(event.target.value)} />
        </label>
        <button className={extraFilterCount ? 'white-action event-filter-button' : 'secondary-action event-filter-button'} aria-label={`Filter events${extraFilterCount ? `, ${extraFilterCount} active` : ''}`} aria-expanded={filtersOpen} aria-controls="event-extra-filters" onClick={() => setFiltersOpen(value => !value)}><Icon name="filter" size={18} /><span>Filters</span>{extraFilterCount > 0 && <span className="filter-count">{extraFilterCount}</span>}</button>
      </div>
      <div className={`events-discovery-controls ${filtersOpen ? 'filters-visible' : ''}`}>
      <div id="event-date-picker" className="events-calendar-row"><EventCalendar selected={selectedDate} dates={matchingEvents.map(event => event.startDate || '')} onSelect={setSelectedDate} /></div>
      {filtersOpen && <section id="event-extra-filters" className="event-refine-panel" aria-label="Refine event results">
        <div className="event-refine-heading"><h2>Refine your search</h2><span>{extraFilterCount ? `${extraFilterCount} active` : 'All experiences'}</span></div>
        <div className="event-extra-filters">
        <label><span>Ticket price</span><select value={maxPrice} onChange={e => setMaxPrice(e.target.value)}><option value="any">Any price</option><option value="10000">Up to BIF 10,000</option><option value="25000">Up to BIF 25,000</option><option value="50000">Up to BIF 50,000</option><option value="100000">Up to BIF 100,000</option></select></label>
        <label><span>Venue / area</span><select value={venue} onChange={e => setVenue(e.target.value)}><option value="any">Anywhere</option>{[...new Set(upcomingEvents.map(event => event.location))].map(location => <option key={location} value={location}>{location}</option>)}</select></label>
        <label><span>Time of day</span><select value={timeOfDay} onChange={e => setTimeOfDay(e.target.value)}><option value="any">Any time</option><option value="daytime">Daytime · before 5 PM</option><option value="evening">Evening · 5 PM onwards</option></select></label>
        <label className="saved-filter"><input type="checkbox" checked={savedOnly} onChange={e => setSavedOnly(e.target.checked)} /><span>Saved events only</span></label>
        </div>
        <p className="event-filter-note">Paid ticket categories are not available in public checkout. Free ticket availability is confirmed when your reservation succeeds.</p>
      </section>}
      </div>
      <div className="events-category-row">
        <span>Browse by category</span>
        <div className="chips" aria-label="Event categories">
          {categories.map(item => <button className={category === item ? 'chip active' : 'chip'} aria-pressed={category === item} onClick={() => setCategory(item)} key={item}>{item}</button>)}
        </div>
      </div>
      <div className="events-results-toolbar">
        <div className="section-heading events-count"><h2>{selectedDate ? 'Events on your date' : 'Upcoming events'}</h2><span className="result-count" role="status">{filteredEvents.length} {filteredEvents.length === 1 ? 'event' : 'events'}</span></div>
        <div className="events-results-actions">
        {hasFilters && <button className="min-h-11 px-3 text-sm underline underline-offset-4" onClick={clearFilters}>Clear filters</button>}
        <label className="event-sort"><span>Sort by</span><select value={sort} onChange={e => setSort(e.target.value)}><option value="date">Soonest first</option><option value="price-up">Price: low to high</option><option value="price-down">Price: high to low</option><option value="name">Event name</option></select></label>
        <div className="event-view-switcher" role="group" aria-label="Event layout"><button aria-label="Grid view" aria-pressed={view === 'grid'} onClick={() => setView('grid')}><Icon name="grid" size={19} /></button><button aria-label="List view" aria-pressed={view === 'list'} onClick={() => setView('list')}><Icon name="list" size={20} /></button></div>
        </div>
      </div>
      {eventGroups.length
        ? <div className="event-date-groups">{eventGroups.map(([date, events]) => <section className={`event-date-group${view === 'list' ? ' is-list-view' : ''}`} key={date} aria-labelledby={`event-date-${date}`}>
            <header className="event-date-header"><h3 id={`event-date-${date}`}>{eventDateHeading(date)}</h3><span>{events.length} {events.length === 1 ? 'event' : 'events'}</span></header>
            <div className={view === 'grid' ? 'events-grid' : 'events-list'}>{events.map(event => <EventCard key={event.id} event={event} variant={view} favorite={data.favoriteEventIds.includes(event.id)} onFavorite={() => { void data.toggleFavorite(event.id); }} onOpen={() => navigate(eventPath(event))} />)}</div>
          </section>)}</div>
        : <div className="events-empty"><h2>No upcoming events found</h2><p>Try a different date, price, or category.</p><button className="white-action" onClick={clearFilters}>Clear filters</button></div>}
    </section>
  </PageFrame>;
}

export function EventPage() {
  const { eventId } = useParams();
  const navigate = useNavigate();
  const data = useAttendeeData();
  const { user } = useAuth();
  const event = data.events.find((item) => item.id === eventId || eventSlug(item.title) === eventId);
  const eventIsPast = event ? isPastEvent(event) : false;
  const relatedEvents = event ? data.events
    .filter(candidate => candidate.id !== event.id && !isPastEvent(candidate))
    .map(candidate => ({ event: candidate, score: Number(candidate.category === event.category) * 2 + (candidate.tags ?? []).filter(tag => (event.tags ?? []).includes(tag)).length }))
    .sort((left, right) => right.score - left.score || left.event.startDate.localeCompare(right.event.startDate))
    .slice(0, 3)
    .map(item => item.event) : [];
  const [checkoutOpen, setCheckoutOpen] = useState(false);
  const [checkoutTierId, setCheckoutTierId] = useState<string | undefined>();

  if (data.loading) return <PageFrame><section className="screen flex items-center justify-center">Loading event…</section></PageFrame>;
  if (data.error || !event) return <PageFrame><section className="screen flex flex-col items-center justify-center gap-4 text-center"><h1>Event unavailable</h1><p>{data.error || 'This event is not currently published.'}</p><button className="white-action" onClick={() => navigate('/events')}>Browse events</button></section></PageFrame>;

  return (
    <>
      <PageFrame>
        <DetailScreen
          event={event}
          isPast={eventIsPast}
          isFavorite={data.favoriteEventIds.includes(event.id)}
          toggleFavorite={() => { void data.toggleFavorite(event.id); }}
          onBack={() => navigate('/')}
          onCheckout={ticketTierId => { if (eventIsPast) return; setCheckoutTierId(ticketTierId); if (!user) { requestSignIn(); return; } setCheckoutOpen(true); }}
        />
      </PageFrame>
      {relatedEvents.length > 0 && <section className="related-events-section" aria-labelledby="related-events-heading">
        <div className="section-heading"><h2 id="related-events-heading">Related events</h2><span className="result-count">{relatedEvents.length} {relatedEvents.length === 1 ? 'event' : 'events'}</span></div>
        <div className="related-events-grid">{relatedEvents.map(relatedEvent => <EventCard key={relatedEvent.id} event={relatedEvent} favorite={data.favoriteEventIds.includes(relatedEvent.id)} onFavorite={() => { void data.toggleFavorite(relatedEvent.id); }} onOpen={() => navigate(eventPath(relatedEvent))} />)}</div>
      </section>}
      {checkoutOpen && (
        <FreeTicketCheckout
          event={event}
          initialTierId={checkoutTierId}
          onClose={() => { setCheckoutOpen(false); setCheckoutTierId(undefined); void data.refresh(); }}
          onViewTicket={(orderId, ticketNumber) => { setCheckoutOpen(false); setCheckoutTierId(undefined); navigate(`/tickets/${orderId}/${ticketNumber}`); }}
        />
      )}
    </>
  );
}

function FreeTicketCheckout({ event, initialTierId, onClose, onViewTicket }: { event: EventItem; initialTierId?: string; onClose: () => void; onViewTicket: (orderId: string, ticketNumber: number) => void }) {
  const { user, profile } = useAuth();
  const attendeeData = useAttendeeData();
  const [reservationKey] = useState(() => crypto.randomUUID());
  const freeTiers = event.ticketTiers.filter(tier => {
    const inventory = ticketInventory(tier);
    return Number(tier.price) === 0 && Number(tier.group_size ?? 1) === 1 && !inventory.expired && inventory.availablePackages > 0 && !isPastEvent(event);
  });
  const [step, setStep] = useState(0);
  const [tierId, setTierId] = useState(() => freeTiers.find(tier => tier.id === initialTierId)?.id ?? freeTiers[0]?.id ?? '');
  const [expandedTierId, setExpandedTierId] = useState<string | null>(null);
  const quantity = 1;
  const [name, setName] = useState(profile?.full_name ?? '');
  const [email, setEmail] = useState(user?.email ?? '');
  const [phone, setPhone] = useState(profile?.phone ?? '');
  const [agreed, setAgreed] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [orderId, setOrderId] = useState<string | null>(null);
  const [issuedTierName, setIssuedTierName] = useState('');
  const [issuedQuantity, setIssuedQuantity] = useState(0);
  const [emailNotice, setEmailNotice] = useState('');
  const accountReservations = attendeeData.orders.filter(order => order.event_id === event.id && ['pending', 'confirmed'].includes(order.status) && order.total === 0);
  const existingReservation = accountReservations.find(order => order.tickets.length > 0);
  const existingTicketNumber = existingReservation ? Math.max(1, existingReservation.tickets.findIndex(ticket => ticket.status !== 'cancelled') + 1) : 1;
  const maxReservationsPerUser = Math.max(1, event.maxReservationsPerUser || 1);
  const hasReachedReservationLimit = accountReservations.length >= maxReservationsPerUser;
  const tier = freeTiers.find(item => item.id === tierId);
  const groupSize = 1;
  const maxQuantity = tier && tier.quantity > tier.sold && !hasReachedReservationLimit && !attendeeData.orderLoading ? 1 : 0;
  const issuedTicket = orderId ? attendeeData.orders.find(order => order.id === orderId)?.tickets[0] : undefined;

  useEffect(() => {
    if (!name && profile?.full_name) setName(profile.full_name);
    if (!phone && profile?.phone) setPhone(profile.phone);
    if (!email && user?.email) setEmail(user.email);
  }, [profile?.full_name, profile?.phone, user?.email, name, phone, email]);

  async function completeFreeBooking() {
    if (!tier || !user || !agreed) return;
    setLoading(true);
    setError('');
    const { error: ageAttestationError } = await supabase.rpc('record_my_18_plus_attestation');
    if (ageAttestationError) {
      setError(ageAttestationError.message);
      setLoading(false);
      return;
    }
    const { data: createdOrderId, error: bookingError } = await supabase.rpc('create_free_ticket_order', {
      p_event_id: event.id,
      p_ticket_tier_id: tier.id,
      p_quantity: quantity,
      p_holder_name: name.trim(),
      p_holder_email: email.trim(),
      p_holder_phone: phone.trim() || null,
      p_reservation_key: reservationKey,
    });
    if (bookingError) {
      if (/already reserved|maximum reservations/i.test(bookingError.message)) {
        await attendeeData.refreshOrders();
        setError(/maximum reservations/i.test(bookingError.message) ? 'You have reached the reservation limit for this event.' : '');
        setStep(0);
        setLoading(false);
        return;
      }
      setError(bookingError.message.includes('Paid tickets')
          ? 'Paid tickets are not available yet.'
          : bookingError.message);
      setLoading(false);
      return;
    }
    const createdId = typeof createdOrderId === 'string' ? createdOrderId : '';
    if (!createdId) {
      setError('The free ticket reservation could not be confirmed. Please try again.');
      setLoading(false);
      return;
    }
    setIssuedTierName(tier.name);
    setIssuedQuantity(1);
    await attendeeData.refreshOrders();
    setOrderId(createdId);
    setLoading(false);
    const delivery = await sendOrderTicketEmails(createdId);
    setEmailNotice(delivery.sentCount > 0
      ? `Ticket confirmation sent to ${email.trim() || user.email}.`
      : 'Your ticket is ready in your QPassa account. Email delivery is temporarily unavailable.');
  }

  const checkoutSteps = ['Tickets', 'Details', 'Review'];
  return <Modal title={orderId ? 'BOOKING CONFIRMED' : 'CHECKOUT'} onClose={onClose} className="checkout-modal">
    {orderId ? <div className="py-6 text-center">
      <span className="mx-auto flex size-16 items-center justify-center rounded-full bg-white text-3xl text-black">✓</span>
      <h2 className="mt-6 text-3xl font-bold">{issuedQuantity === 1 ? 'Ticket issued successfully.' : 'Tickets issued successfully.'}</h2>
      <p className="mt-3 text-base text-[#c7c7c7]">{issuedQuantity} × {issuedTierName} for {event.title}</p>
      <div className="checkout-notice mt-6"><strong>Your ticket is valid and ready.</strong><p>No payment was taken. {issuedQuantity > 1 ? `All ${issuedQuantity} tickets` : 'Your ticket'} are saved to your QPassa account.</p></div>
      {issuedTicket?.qr_code && <div className="mt-5 rounded-2xl border border-white/15 bg-[#292929] p-4"><p className="text-sm font-semibold">Ticket 1 of {issuedQuantity}</p><TicketQr value={issuedTicket.qr_code} /><p className="break-all text-center text-xs text-[#bdbdbd]">{issuedTicket.qr_code}</p></div>}
      {emailNotice && <p role="status" className="mt-4 text-sm text-[#c7c7c7]">{emailNotice}</p>}
      <NavLink className="white-action mt-6 w-full" to={`/orders/${orderId}`} onClick={onClose}>View order and tickets →</NavLink>
      <button className="mt-3 min-h-11 text-sm underline" onClick={onClose}>Back to event</button>
    </div> : <>
      <h2 className="mt-4 text-2xl font-bold">{checkoutSteps[step] === 'Tickets' ? 'Choose your tickets' : checkoutSteps[step] === 'Details' ? 'Your attendee details' : 'Review free booking'}</h2>
      <div className="mt-5 flex gap-2" aria-label="Checkout progress">{checkoutSteps.map((label, index) => <span key={label} aria-current={step === index ? 'step' : undefined} className={`flex-1 rounded-full px-2 py-3 text-center text-sm ${step === index ? 'bg-white font-bold text-black' : 'bg-[#303030] text-[#c7c7c7]'}`}>{index + 1}. {label}</span>)}</div>
      <div className="checkout-summary mt-5">{event.image && <img src={event.image} alt="" />}<div><h3 className="font-bold">{event.title}</h3><p>{eventScheduleLabel(event)}</p><p>Venue: {event.location}</p></div></div>

      {step === 0 && <div className="mt-6">
        {event.ticketTiers.length ? <fieldset><legend className="mb-3 text-sm font-semibold">Ticket type</legend><div className="space-y-3">{event.ticketTiers.map(option => {
          const isFree = Number(option.price) === 0;
          const inventory = ticketInventory(option);
          const canChoose = isFree && !inventory.expired && inventory.availablePackages > 0 && !isPastEvent(event);
          const availabilityLabel = isPastEvent(event)
            ? 'Event ended'
            : inventory.expired
              ? 'Sales ended'
              : inventory.availablePackages < 1
                ? 'Sold out'
                : isFree
                  ? `${inventory.availablePackages} ${inventory.groupSize > 1 ? 'bookings' : 'free tickets'} available`
                  : 'Not available yet. Paid ticket sales are not supported.';
          const detailsExpanded = expandedTierId === option.id;
          return <div className="checkout-ticket-tier" key={option.id}>
            <label className={`ticket-option ${canChoose && tierId === option.id ? 'chosen' : ''} ${!canChoose ? 'opacity-60' : ''}`}>
              <input type="radio" name="ticket-type" checked={canChoose && tierId === option.id} disabled={!canChoose} onChange={() => { setTierId(option.id); setError(''); }} />
              <span className="flex-1"><strong className="block text-sm">{option.name}</strong><span className="mt-1 block text-sm text-[#bdbdbd]">{availabilityLabel}</span></span>
              <strong>{isFree ? 'Free' : formatPrice(option.price)}</strong>
            </label>
            <button type="button" className="checkout-ticket-detail-toggle" aria-expanded={detailsExpanded} aria-controls={`ticket-details-${option.id}`} onClick={() => setExpandedTierId(detailsExpanded ? null : option.id)}>
              {detailsExpanded ? 'Hide ticket information' : 'View ticket information'}
            </button>
            {detailsExpanded && <div className="checkout-ticket-details" id={`ticket-details-${option.id}`}>
              {option.description && <EventRichTextContent value={option.description} className="checkout-ticket-description" />}
              <div className="checkout-ticket-facts">
                {option.ticket_type === 'consumable' && <span>{option.consumable_amount ? `Consumable · ${option.consumable_amount} included` : 'Consumable ticket'}</span>}
                {option.ticket_type === 'non_consumable' && <span>Standard entry</span>}
                {inventory.groupSize > 1 && <span>Includes {inventory.groupSize} tickets per booking</span>}
                {option.expires_at && <span>Sales end {eventDateLabel(option.expires_at)}</span>}
              </div>
              {option.extra_info && <p>{option.extra_info}</p>}
              {!option.description && !option.ticket_type && inventory.groupSize <= 1 && !option.expires_at && !option.extra_info && <p>The organiser has not added additional information for this ticket.</p>}
            </div>}
          </div>;
        })}</div></fieldset> : <p className="checkout-notice"><strong>Tickets are not available yet.</strong><span className="mt-2 block">This event has no in-stock ticket types.</span></p>}
        {event.ticketTiers.some(option => Number(option.price) > 0) && <p role="status" className="checkout-notice mt-4"><strong>Paid tickets are not available yet.</strong><span className="mt-2 block">Checkout is currently available for free tickets only.</span></p>}
        {tier && <div className="mt-6 flex items-center justify-between gap-3"><span className="text-sm">Reservations for this account</span><span className="text-sm font-semibold">{accountReservations.length} / {maxReservationsPerUser}</span></div>}
        <dl className="my-6 space-y-3 border-y border-[#ffffff24] py-5 text-sm"><div className="flex justify-between"><dt>{quantity * groupSize} free tickets</dt><dd>{formatPrice(0)}</dd></div><div className="flex justify-between pt-2 text-lg font-bold"><dt>Total</dt><dd>{formatPrice(0)}</dd></div></dl>
        {error && <p role="alert" className="mb-4 text-sm text-[#ffc8c8]">{error}</p>}
        {hasReachedReservationLimit && existingReservation
          ? <button className="white-action w-full" onClick={() => onViewTicket(existingReservation.id, existingTicketNumber)}>Reservation limit reached · View ticket →</button>
          : <button className="white-action w-full" disabled={!tier || maxQuantity < 1} onClick={() => { setError(''); setStep(1); }}>Continue to details →</button>}
      </div>}

      {step === 1 && <form className="mt-6" onSubmit={event => { event.preventDefault(); if (name.trim().length < 2) { setError('Please enter your full name.'); return; } setError(''); setStep(2); }}>
        <div className="space-y-5"><label className="attendee-field"><span>Full name</span><input required minLength={2} autoComplete="name" value={name} onChange={event => setName(event.target.value)} /></label><label className="attendee-field"><span>Account email</span><input required type="email" autoComplete="email" value={user?.email ?? email} readOnly /></label><label className="attendee-field"><span>Phone number (optional)</span><input type="tel" autoComplete="tel" value={phone} onChange={event => setPhone(event.target.value)} /></label></div>
        <p className="mt-4 text-sm leading-relaxed text-[#bdbdbd]">Ticket details are used to issue the free booking to your QPassa account.</p>
        {error && <p role="alert" className="mt-3 text-sm text-[#ffc8c8]">{error}</p>}
        <div className="mt-6 flex gap-3"><button type="button" className="secondary-action" onClick={() => setStep(0)}>Back</button><button className="white-action flex-1">Review booking →</button></div>
      </form>}

      {step === 2 && <div className="mt-6">
        <div className="flex items-start justify-between gap-3 rounded-2xl bg-[#292929] p-4"><div className="min-w-0"><p className="text-sm text-[#bdbdbd]">EVENT</p><strong className="mt-2 block">{event.title}</strong><p className="mt-1 text-sm text-[#ccc]">{eventScheduleLabel(event)}</p><p className="mt-1 text-sm text-[#ccc]">Venue: {event.location}</p><p className="mt-4 text-sm text-[#bdbdbd]">LEAD ATTENDEE</p><strong className="mt-2 block">{name}</strong><p className="mt-1 break-all text-sm text-[#ccc]">{email}</p><p className="mt-2 text-sm">{quantity * groupSize} × {tier?.name}{groupSize > 1 ? ` (${quantity} bookings)` : ''}</p></div><button className="min-h-11 text-sm underline" onClick={() => setStep(1)}>Edit</button></div>
        <dl className="my-6 space-y-3 border-y border-[#ffffff24] py-5 text-sm"><div className="flex justify-between"><dt>Tickets</dt><dd>{formatPrice(0)}</dd></div><div className="flex justify-between pt-2 text-lg font-bold"><dt>Total · BIF</dt><dd>{formatPrice(0)}</dd></div></dl>
        <div className="checkout-notice"><strong>Free booking · no payment needed</strong><p>This checkout only issues tickets with a zero price. Paid tickets are not available yet.</p></div>
        {(event.refundPolicy || event.entryPolicy || event.termsAndConditions) && <section className="checkout-event-policies mt-5"><h3>Event policies</h3>{event.entryPolicy && <div><strong>Entry requirements</strong><EventRichTextContent className="checkout-event-policy-copy" value={event.entryPolicy} /></div>}{event.refundPolicy && <div><strong>Refund policy</strong><EventRichTextContent className="checkout-event-policy-copy" value={event.refundPolicy} /></div>}{event.termsAndConditions && <div><strong>Terms & conditions</strong><EventRichTextContent className="checkout-event-policy-copy" value={event.termsAndConditions} /></div>}</section>}
        <label className="mt-5 flex items-center gap-2 whitespace-nowrap text-[11px] leading-tight"><input className="m-0 shrink-0" type="checkbox" checked={agreed} onChange={event => setAgreed(event.target.checked)} /><span>I confirm I’m 18+ and accept the event terms &amp; conditions.</span></label>
        {error && <p role="alert" className="mt-3 text-sm text-[#ffc8c8]">{error}</p>}
        <div className="mt-6 flex gap-3"><button className="secondary-action" onClick={() => setStep(1)}>Back</button><button className="white-action flex-1" disabled={!agreed || loading} onClick={() => void completeFreeBooking()}>{loading ? 'Issuing tickets…' : 'Complete free booking'}</button></div>
      </div>}
    </>}
  </Modal>;
}

export function OrganizersPage() {
  const navigate = useNavigate();
  const data = useAttendeeData();

  return (
    <PageFrame>
      <OrganizersScreen
        organizers={data.organizers}
        onBack={() => navigate('/')}
        followed={data.followedOrganizerIds}
        toggleFollow={id => { void data.toggleFollow(id); }}
      />
    </PageFrame>
  );
}

export function NotFoundPage() {
  const navigate = useNavigate();

  return (
    <main className="not-found">
      <span>404</span>
      <h1>This event has left the stage</h1>
      <p>The page you were looking for is no longer available.</p>
      <button onClick={() => navigate('/')}>Explore events</button>
    </main>
  );
}

type LegalSubsection = { heading: string; paragraphs?: string[]; bullets?: string[]; afterList?: string[] };
type LegalSection = { heading: string; paragraphs?: string[]; bullets?: string[]; steps?: string[]; afterList?: string[]; afterSteps?: string[]; subsections?: LegalSubsection[] };

const privacySections: LegalSection[] = [
  {
    heading: '1. Who is responsible for your information?',
    paragraphs: [
      'The data controller is the legal entity responsible for determining the purposes and means of personal data processing.',
      'Legal operator: [Full registered legal name]',
      'Trading name: QPassa [confirm legal relationship]',
      'Registration jurisdiction and number: [To be verified]',
      'Registered address: [To be verified]',
      'Privacy contact: [Official privacy email]',
      'These details must be completed before publication.',
    ],
  },
  {
    heading: '2. Personal information we handle',
    paragraphs: ['The information processed depends on your relationship with QPassa and the features you use.'],
    subsections: [
      { heading: 'A. Account and authentication information', paragraphs: ['This may include:'], bullets: ['Authentication user identifier.', 'Email address.', 'Full name.', 'Phone number.', 'Profile image or avatar.', 'Account role.', 'Account creation information.', 'Sign-in identity information.'], afterList: ['QPassa supports email/password authentication and Google OAuth.'] },
      { heading: 'B. Attendee preferences', paragraphs: ['For signed-in attendees, QPassa may process:'], bullets: ['Saved event identifiers.', 'Followed organizer identifiers.', 'Profile preferences.', 'Event recommendation preference settings.'], afterList: ['These features help manage your account and preferences.'] },
      { heading: 'C. Event and organizer information', paragraphs: ['Information associated with events and organizers may include:'], bullets: ['Event title and description.', 'Event category.', 'Date and time.', 'Venue and city.', 'Optional venue coordinates.', 'Event images.', 'Ticket categories and prices.', 'Organizer name, biography, logo and contact details.', 'Event-specific policies and conditions.'], afterList: ['Much of this information is supplied by event organizers and may be publicly displayed.'] },
      { heading: 'D. Reservations and ticket information', paragraphs: ['When you reserve eligible free tickets, QPassa may process:'], bullets: ['Event and ticket category identifiers.', 'Reservation quantity.', 'Order status.', 'Order total.', 'Attendee or ticket-holder name.', 'Email address.', 'Optional phone number.', 'Ticket identifiers.', 'QR code references.', 'Ticket status.', 'Reservation and issuance timestamps.'], afterList: ['The public attendee reservation process currently supports zero-price tickets only.', 'No payment is collected through this free-ticket checkout.'] },
      { heading: 'E. Organizer application information', paragraphs: ['If you apply to become an organizer, QPassa may process:'], bullets: ['Organization name and contact information.', 'Organization address and country.', 'Verification information and uploaded documents.', 'Application status and review history.'], afterList: ['Organizer application documents are restricted to the applicant and authorized platform administrators.'] },
      { heading: 'F. Browser and device preferences', paragraphs: ['The reviewed application includes browser-based storage for certain preferences, including theme and consent preferences in the relevant application surfaces.', 'Other technical information may be processed by authentication, hosting and service providers.', 'The exact production analytics and tracking configuration is still being verified.'] },
    ],
  },
  {
    heading: '3. How we use personal information',
    paragraphs: ['Depending on the feature, QPassa may process information to:'],
    bullets: [
      'Create and maintain user accounts.', 'Authenticate users.', 'Display events and organizer profiles.',
      'Save event and organizer preferences.', 'Facilitate eligible free-ticket reservations.',
      'Generate and manage issued tickets.', 'Support ticket validation and check-in.',
      'Enable approved organizer event management.',
      'Maintain platform administration and security.', 'Respond to support requests.',
      'Investigate misuse and fraudulent activity.', 'Meet legal and regulatory obligations.',
    ],
    afterList: ['We aim to use information only for purposes that are relevant to the operation of the platform and supported by an appropriate legal basis.'],
  },
  {
    heading: '4. Legal basis for processing',
    paragraphs: ['Depending on the circumstances and applicable law, QPassa may rely on:'],
    subsections: [
      { heading: 'Contractual necessity', paragraphs: ['Processing necessary to provide requested account, reservation or platform services.'] },
      { heading: 'Consent', paragraphs: ['Processing based on your freely given consent, where consent is the appropriate legal basis.'] },
      { heading: 'Legal obligations', paragraphs: ['Processing required to meet applicable legal or regulatory requirements.'] },
      { heading: 'Legitimate interests', paragraphs: ['Processing necessary for legitimate platform operations, security and administration, where permitted by law and where your rights do not override those interests.'] },
    ],
    afterList: ['The precise legal basis will be determined for each processing activity.'],
  },
  {
    heading: '5. Public information and event organizers',
    paragraphs: [
      'Published event and organizer information may be accessible to visitors without an account.',
      'Organizers are responsible for the information and materials they publish.',
      'QPassa may display organizer-provided information through event listings and organizer profiles.',
      'Users should understand that publicly displayed event information is not necessarily personal information collected directly by QPassa.',
    ],
  },
  {
    heading: '6. How information is shared',
    paragraphs: ['Information may be accessible to or shared with the following categories of recipients where necessary and authorized.'],
    subsections: [
      { heading: 'Event organizers', paragraphs: ['Organizers may access relevant reservation, order and attendee information to manage their events.'] },
      { heading: 'Platform administrators', paragraphs: ['Authorized administrators may access information necessary for platform oversight, support, security and operational management.'] },
      { heading: 'Technology providers', paragraphs: ['QPassa uses or has source-level integrations with:'], bullets: ['Supabase for authentication, database and backend services.', 'Google for OAuth authentication and Maps functionality.', 'Resend for ticket email delivery when configured.'], afterList: ['The production configuration and actual processing activities of each provider must be confirmed.'] },
      { heading: 'Analytics and advertising providers', paragraphs: ['The application source contains consent-gated Google Analytics and Meta Pixel integration code in the internal application.', 'The product owner has confirmed that only one of these services is active on the public attendee website. The identity of that active provider and its production configuration remain to be verified.', 'QPassa will identify the actual active provider, relevant data collected and applicable consent controls in the final deployed notice.', 'We do not claim that both services are active on the public attendee website.'] },
    ],
  },
  {
    heading: '7. International processing and data transfers',
    paragraphs: [
      'QPassa uses third-party technology infrastructure.',
      'Some providers may process information in countries outside Burundi.',
      'The production hosting and processing locations of Supabase and other relevant providers have not yet been confirmed.',
      'Before international transfers take place, QPassa will assess the applicable legal requirements, destination protections and safeguards.',
      'Where required, appropriate approvals or safeguards will be implemented in accordance with applicable data protection law.',
    ],
  },
  {
    heading: '8. Data security',
    paragraphs: ['QPassa aims to protect personal information through appropriate technical and organizational measures.', 'These may include:'],
    bullets: ['Authentication and access controls.', 'Role-based permissions.', 'Restricted database access.', 'Security monitoring.', 'Protection against unauthorized disclosure.', 'Backup and recovery procedures.', 'Incident response processes.'],
    afterList: ['The existence of security-related features in the source code does not, by itself, establish that all controls are correctly configured in production.', 'No internet-based service can guarantee absolute security.'],
  },
  {
    heading: '9. Data retention',
    paragraphs: ['QPassa retains information only for as long as necessary for its relevant purposes and applicable legal obligations.', 'Retention requirements may differ for:'],
    bullets: ['Account and profile information.', 'Reservations and orders.', 'Issued tickets.', 'Event and organizer records.', 'Financial and sales records.', 'Support communications.', 'Authentication and security logs.', 'Backups.'],
    afterList: ['Specific retention periods have not yet been confirmed.', 'QPassa will establish a documented retention schedule and apply appropriate deletion, anonymization or restricted-retention procedures.'],
  },
  {
    heading: '10. Your privacy rights',
    paragraphs: ['Subject to applicable law, you may have the right to:'],
    bullets: ['Request access to your personal information.', 'Request correction of inaccurate information.', 'Request deletion where legally applicable.', 'Object to certain processing activities.', 'Withdraw consent where consent is the applicable legal basis.', 'Request portability where the relevant conditions are met.', 'Seek information about how your information is used.'],
    afterList: ['Requests should be submitted to:', 'Privacy contact: [Official privacy email]', 'QPassa will verify requests and respond within the timeframes required by applicable law.', 'Certain information may need to be retained where there is a lawful obligation or other valid legal basis.'],
  },
  {
    heading: '11. Cookies and similar technologies',
    paragraphs: [
      'QPassa’s reviewed source includes browser-based preference storage and consent-related functionality.',
      'The technologies used on the public attendee website must be assessed against the actual production configuration.',
      'Where analytics or advertising technologies require consent, the appropriate consent mechanism must be provided.',
      'Users should have access to understandable information about the relevant technologies and how to change or withdraw applicable consent.',
    ],
  },
  {
    heading: '12. Children’s privacy',
    paragraphs: ['QPassa account registration is intended for individuals aged 18 years and above.', 'By registering, you confirm that you meet this requirement.', 'Events may impose additional admission restrictions.'],
  },
  {
    heading: '13. Third-party websites and services',
    paragraphs: [
      'QPassa may provide links or integrations with third-party services, including maps and social or communication platforms.',
      'When you access those services, their own privacy policies and terms may apply.',
      'QPassa does not control the privacy practices of independent third-party services.',
    ],
  },
  {
    heading: '14. Changes to this Privacy Notice',
    paragraphs: [
      'We may update this Privacy Notice to reflect changes to the platform, technology, business operations or applicable legal requirements.',
      'The latest version will be published on this page with an updated effective date.',
    ],
  },
  {
    heading: '15. Contact us',
    paragraphs: [
      'For questions about this Privacy Notice or your personal information:',
      'QPassa',
      'Legal operator: [Full registered legal name]',
      'Privacy email: [Official privacy email]',
      'Support email: [Official support email]',
      'Telephone: [Official telephone number]',
      'Registered address: [Registered address]',
      'Website: [Official website]',
    ],
  },
];

const termsSections: LegalSection[] = [
  {
    heading: '1. About QPassa',
    paragraphs: [
      'QPassa is an event discovery and ticketing platform that connects attendees with published events and organizers.',
      'The platform provides different services to:',
    ],
    bullets: ['Public visitors.', 'Registered attendees.', 'Approved event organizers.', 'Platform administrators.'],
  },
  {
    heading: '2. Eligibility',
    paragraphs: ['QPassa account registration is restricted to individuals aged 18 years and above.', 'By creating an account, you confirm that:', 'Events may impose additional admission age restrictions. Meeting the account eligibility requirement does not automatically qualify you for admission to every event.'],
    bullets: ['You are at least 18 years old.', 'The information you provide is accurate.', 'You will keep your account information reasonably up to date.', 'You will use the platform lawfully.'],
  },
  {
    heading: '3. Accounts and account security',
    paragraphs: [
      'Certain QPassa services require registration and authentication.',
      'Users may register and sign in using the authentication methods made available by QPassa, including email/password and Google authentication.',
      'You are responsible for:',
    ],
    bullets: [
      'Maintaining the confidentiality of your login credentials.',
      'Protecting access to your account.',
      'Providing accurate account information.',
      'Informing QPassa if you suspect unauthorized account activity.',
    ],
    afterList: [
      'You must not share your credentials, impersonate another person or attempt to access accounts that do not belong to you.',
      'QPassa may restrict or suspend accounts where there is reasonable evidence of misuse, fraud, security threats or violations of these Terms, subject to applicable law.',
    ],
  },
  {
    heading: '4. Event discovery and information',
    paragraphs: [
      'QPassa allows visitors to discover published events and explore organizer profiles.',
      'Event information may include:',
    ],
    bullets: [
      'Event title and description.', 'Category.', 'Date and time.', 'Venue and location.',
      'Organizer information.', 'Ticket categories and availability.', 'Other information provided by the organizer.',
    ],
    afterList: [
      'Event listings and event-specific information are supplied by organizers.',
      'Organizers are responsible for the accuracy and completeness of the information they publish.',
      'QPassa provides the digital platform for displaying this information and does not independently guarantee every organizer-provided statement.',
      'Users should review event details before making decisions about attending.',
    ],
  },
  {
    heading: '5. Free ticket reservations',
    paragraphs: ['QPassa currently supports attendee self-service reservations for eligible zero-price tickets.', 'To reserve an eligible free ticket:'],
    steps: [
      'Sign in to your QPassa account.',
      'Select an eligible published event.',
      'Choose an available free ticket category.',
      'Provide the required attendee information.',
      'Submit your reservation.',
    ],
    afterSteps: [
      'The reservation process is subject to availability, event eligibility, ticket limits and platform validation.',
      'The MVP allows one free single-attendee ticket per account for each event. Reservations require a verified account email.',
      'A successful reservation creates a confirmed order and associated tickets according to the applicable ticket configuration.',
      'A ticket category displayed on the platform may not necessarily be available for self-service reservation.',
    ],
  },
  {
    heading: '6. Paid tickets and payment services',
    paragraphs: [
      'The public attendee checkout currently supports free tickets only.',
      'Paid attendee checkout is not currently operational.',
      'The presence of a paid ticket category or price on an event listing does not mean that the attendee can complete a paid purchase through the public checkout.',
      'QPassa does not currently represent the public free-ticket reservation process as a payment transaction.',
      'Any future paid-ticket purchasing channel will be subject to separate operational instructions, applicable terms, disclosed payment methods and any required legal or regulatory arrangements.',
    ],
  },
  {
    heading: '7. Tickets and entry',
    paragraphs: ['Tickets issued through QPassa may include a unique identifier and QR code.', 'Users should:'],
    bullets: [
      'Keep their tickets accessible.', 'Protect their ticket information.',
      'Present the appropriate ticket when requested by event staff.',
      'Follow the admission requirements established by the organizer.',
    ],
    afterList: [
      'Ticket statuses may include valid, used or cancelled.',
      'Event staff may use the applicable validation and check-in process to verify tickets.',
      'A valid QPassa ticket does not override an organizer’s lawful admission requirements or event-specific restrictions.',
      'Ticket transfer, resale and replacement conditions must follow the applicable event rules and any additional QPassa functionality or policies.',
    ],
  },
  {
    heading: '8. Event organizers',
    paragraphs: ['Organizers are responsible for the events and information they publish.', 'Organizers using QPassa agree to:'],
    bullets: [
      'Provide accurate event information.',
      'Maintain appropriate rights to publish event content.',
      'Configure ticket categories and inventory accurately.',
      'Communicate important changes to attendees.',
      'Comply with applicable laws and event requirements.',
      'Provide accurate entry, cancellation and refund conditions.',
      'Fulfil their obligations to attendees.',
      'Use attendee information only for authorized and lawful purposes.',
    ],
    afterList: [
      'Organizers are responsible for the delivery, management and cancellation of their events.',
      'QPassa may restrict event listings that violate platform requirements or applicable law.',
    ],
  },
  {
    heading: '9. Organizer access',
    paragraphs: [
      'Organizer access is available to an account after its application has been reviewed and approved by QPassa.',
      'The current MVP provides organizer tools for event information, free single-attendee ticket categories, inventory and reservations.',
      'Organizer accounts are responsible for protecting their credentials and using attendee information only for legitimate event operations.',
    ],
  },
  {
    heading: '10. Event changes, cancellations and postponements',
    paragraphs: [
      'Organizers are responsible for managing and communicating event changes, postponements and cancellations.',
      'Attendees should check event updates and follow official organizer communications.',
      'An organizer may submit an event cancellation request for QPassa review. QPassa may approve or reject that request and may notify attendees of an approved cancellation.',
      'Attendees should check event updates and contact the organizer with event-specific questions.',
    ],
  },
  {
    heading: '11. Refunds',
    paragraphs: [
      'The public QPassa attendee checkout currently accepts eligible free reservations only and does not collect payment.',
      'There is no payment to refund for a free reservation. Contact the event organizer for event-specific changes or admission arrangements.',
      'QPassa does not currently offer automated payment or refund processing through the public attendee platform.',
    ],
  },
  {
    heading: '12. Organizer fees and subscriptions',
    paragraphs: [
      'The current public MVP does not charge attendees for free-ticket reservations and does not operate paid attendee checkout or payment processing.',
      'No organizer subscription, transaction charge or commission is represented as active by these Terms. Any future charge will require separate disclosure and applicable agreement before it is applied.',
    ],
  },
  {
    heading: '13. Intellectual property',
    paragraphs: [
      'The QPassa platform, its software, branding, visual identity, interface and original platform materials are protected by applicable intellectual property laws.',
      'Users and organizers retain responsibility for the content they submit.',
      'By submitting content to QPassa, users authorize QPassa to use, display, store and process that content as reasonably necessary to provide and operate the relevant platform services.',
      'Organizers must have the necessary permissions to publish event descriptions, images, logos and other materials.',
    ],
  },
  {
    heading: '14. Prohibited activities',
    paragraphs: ['Users must not:'],
    bullets: [
      'Use QPassa for unlawful purposes.', 'Publish fraudulent or misleading events.',
      'Attempt to manipulate ticket inventory.', 'Create fraudulent accounts.',
      'Interfere with platform security.', 'Access restricted systems without authorization.',
      'Distribute malware or harmful content.', 'Misuse ticket QR codes.',
      'Collect or disclose personal information unlawfully.', 'Infringe intellectual property rights.',
    ],
  },
  {
    heading: '15. Platform availability',
    paragraphs: [
      'QPassa aims to maintain a reliable platform but does not guarantee uninterrupted access.',
      'Services may be unavailable due to maintenance, technical failures, network disruptions, security incidents or circumstances outside reasonable control.',
      'QPassa may update or modify its features as the platform develops, subject to applicable law and contractual obligations.',
    ],
  },
  {
    heading: '16. Suspension and termination',
    paragraphs: [
      'QPassa may restrict or suspend access where necessary to protect users, events, platform security or compliance obligations.',
      'Where appropriate and legally permissible, affected users may be informed of the reason and available review process.',
      'Account closure and the handling of associated personal information remain subject to applicable privacy laws and record-retention obligations.',
    ],
  },
  {
    heading: '17. Liability and responsibilities',
    paragraphs: [
      'Organizers remain responsible for event delivery, accuracy of event information, admission arrangements and applicable refunds.',
      'QPassa is responsible for operating its platform in accordance with its applicable obligations.',
      'Nothing in these Terms excludes liability or consumer rights that cannot lawfully be excluded.',
      'Any limitations of liability must be interpreted consistently with applicable law.',
    ],
  },
  {
    heading: '18. Complaints and disputes',
    paragraphs: [
      'Users should first contact QPassa through the official support channels to report complaints or platform-related problems.',
      'Event-specific disputes may also need to be directed to the relevant organizer.',
    ],
  },
  {
    heading: '19. Changes to these Terms',
    paragraphs: [
      'QPassa may revise these Terms as the platform develops or legal requirements change.',
      'The updated version will be published with a revised effective date.',
      'Where legally required, users will be notified of material changes.',
    ],
  },
];

export function LegalPage({ kind }: { kind: 'privacy' | 'terms' }) {
  const privacy = kind === 'privacy';
  const sections = privacy ? privacySections : termsSections;
  return (
    <PageFrame>
      <section className="screen legal-screen">
        <div className="mx-auto w-full max-w-3xl">
          <NavLink className="inline-flex min-h-11 items-center gap-2 text-sm text-[#ccc]" to="/"><Icon name="arrow" />Back to events</NavLink>
          <p className="mt-7 text-sm tracking-[.15em] text-[#bdbdbd]">QPASSA</p>
          <h1 className="mt-3 text-4xl font-bold">{privacy ? 'Privacy Notice' : 'Terms of Use'}</h1>
          {privacy ? <div className="mt-4 space-y-3 text-base leading-relaxed text-[#ccc]">
            <p><strong className="text-white">Effective date:</strong> [Publication date]</p>
            <p>QPassa respects your privacy and is committed to handling personal information responsibly.</p>
            <p>This Privacy Notice explains what information may be processed when you use QPassa, why it is used, how it supports platform operations and what rights may be available to you under applicable law.</p>
            <p>It applies to public visitors, registered attendees, approved event organizers and platform administrators.</p>
          </div> : <div className="mt-4 space-y-2 text-base leading-relaxed text-[#ccc]">
            <p><strong className="text-white">Effective date:</strong> [Publication date]</p>
            <p>Welcome to QPassa.</p>
            <p>These Terms of Use govern access to and use of the QPassa website, platform and related services.</p>
            <p>By accessing or using QPassa, you agree to these Terms. If you do not agree, you should not use the services covered by these Terms.</p>
          </div>}
          <div className="mt-9 space-y-8">
            {sections.map(section => <section key={section.heading}>
              <h2 className="text-xl font-bold">{section.heading}</h2>
              <div className="mt-3 space-y-3 text-base leading-relaxed text-[#ccc]">
                {section.paragraphs?.map((paragraph, index) => <p key={`paragraph-${index}`}>{paragraph}</p>)}
                {section.bullets && <ul className="list-disc space-y-2 pl-6">{section.bullets.map(item => <li key={item}>{item}</li>)}</ul>}
                {section.steps && <ol className="list-decimal space-y-2 pl-6">{section.steps.map(item => <li key={item}>{item}</li>)}</ol>}
                {section.afterList?.map((paragraph, index) => <p key={`after-list-${index}`}>{paragraph}</p>)}
                {section.afterSteps?.map((paragraph, index) => <p key={`after-steps-${index}`}>{paragraph}</p>)}
                {section.subsections?.map(subsection => <section className="mt-5 space-y-3" key={subsection.heading}>
                  <h3 className="text-lg font-bold">{subsection.heading}</h3>
                  {subsection.paragraphs?.map((paragraph, index) => <p key={`subparagraph-${index}`}>{paragraph}</p>)}
                  {subsection.bullets && <ul className="list-disc space-y-2 pl-6">{subsection.bullets.map(item => <li key={item}>{item}</li>)}</ul>}
                  {subsection.afterList?.map((paragraph, index) => <p key={`sub-after-list-${index}`}>{paragraph}</p>)}
                </section>)}
              </div>
            </section>)}
          </div>
          {!privacy && <p className="mt-10 border-t border-white/15 pt-6 text-base leading-relaxed text-[#ccc]">By using QPassa, you acknowledge that you have read these Terms of Use.</p>}
          {privacy && <p className="mt-10 border-t border-white/15 pt-6 text-base leading-relaxed text-[#ccc]">We take privacy seriously and aim to handle your information transparently and responsibly.</p>}
        </div>
      </section>
    </PageFrame>
  );
}
