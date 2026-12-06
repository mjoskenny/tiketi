import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { useAuth } from '../../../src/context/AuthContext';
import { requestSignIn } from './auth-request';
import { supabase } from '../../../src/lib/supabase';

export type AttendeeTicketTier = {
  id: string;
  name: string;
  price: number;
  maxReservationsPerUser: number;
  quantity: number;
  sold: number;
  group_size?: number | null;
  expires_at?: string | null;
  description?: string | null;
  ticket_type?: 'consumable' | 'non_consumable' | null;
  consumable_amount?: number | null;
  extra_info?: string | null;
};

export type AttendeeEvent = {
  id: string;
  organizerId: string;
  title: string;
  category: string;
  tags?: string[];
  date: string;
  startDate: string;
  endDate?: string | null;
  day: string;
  month: string;
  time: string;
  endTime?: string | null;
  location: string;
  address?: string | null;
  venueLatitude?: number | null;
  venueLongitude?: number | null;
  organizer: string;
  organizerLogo?: string | null;
  price: number;
  maxReservationsPerUser: number;
  attending: string;
  imagePosition: string;
  tint: string;
  image?: string;
  description?: string | null;
  refundPolicy?: string | null;
  entryPolicy?: string | null;
  termsAndConditions?: string | null;
  ticketTiers: AttendeeTicketTier[];
};

export type AttendeeOrganizer = {
  id: string;
  name: string;
  events: string;
  color: string;
  logo?: string | null;
  description?: string | null;
  city?: string | null;
};

export type AttendeeTicket = {
  id: string;
  qr_code: string;
  status: string;
  holder_name: string | null;
  holder_email: string | null;
  created_at: string;
  tier: string;
};

export type AttendeeOrder = {
  id: string;
  event_id: string | null;
  status: string;
  subtotal: number;
  service_fee: number;
  total: number;
  payment_method: string | null;
  created_at: string;
  title: string;
  date: string;
  eventStartDate: string;
  endDate: string | null;
  time: string;
  endTime: string | null;
  location: string;
  image?: string;
  quantity: number;
  tier: string;
  tickets: AttendeeTicket[];
};

type DataState = {
  events: AttendeeEvent[];
  organizers: AttendeeOrganizer[];
  favoriteEventIds: string[];
  followedOrganizerIds: string[];
  orders: AttendeeOrder[];
  orderLoading: boolean;
  loading: boolean;
  error: string;
  refresh: () => Promise<void>;
  refreshOrders: () => Promise<void>;
  toggleFavorite: (eventId: string) => Promise<void>;
  toggleFollow: (organizerId: string) => Promise<void>;
};

const DataContext = createContext<DataState | null>(null);
const palette = ['#ef8b38', '#ea4f51', '#80aeb5', '#d05245', '#bfc5a0', '#d5b24b', '#927477'];

function attendeeDate(value: string) {
  const date = new Date(`${value}T12:00:00`);
  return {
    date: date.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }),
    startDate: value,
    day: String(date.getDate()).padStart(2, '0'),
    month: date.toLocaleDateString('en', { month: 'short' }).toUpperCase(),
  };
}

export function AttendeeDataProvider({ children }: { children: ReactNode }) {
  const { user, profile, refreshProfile } = useAuth();
  const [events, setEvents] = useState<AttendeeEvent[]>([]);
  const [organizers, setOrganizers] = useState<AttendeeOrganizer[]>([]);
  const [followedOrganizerIds, setFollowedOrganizerIds] = useState<string[]>([]);
  const [orders, setOrders] = useState<AttendeeOrder[]>([]);
  const [orderLoading, setOrderLoading] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  const refresh = async () => {
    setLoading(true);
    setError('');
    const { data, error: queryError } = await supabase
      .from('events')
      .select('id, organizer_id, title, category, date, end_date, time, end_time, venue, city, venue_latitude, venue_longitude, cover_image, tags, description, refund_policy, entry_policy, terms_and_conditions, status, max_reservations_per_user, organizers(id, name, description, logo_url, city), ticket_tiers(id, name, price, quantity, sold, group_size, expires_at, description, ticket_type, consumable_amount, extra_info)')
      .eq('status', 'published')
      .is('deleted_at', null)
      .order('date', { ascending: true });
    if (queryError) {
      setError('Events could not be loaded from QPassa. Please try again.');
      setEvents([]);
      setOrganizers([]);
      setLoading(false);
      return;
    }

    const rows = (data ?? []) as any[];
    const mapped = rows.map((row, index): AttendeeEvent => {
      const organizer = Array.isArray(row.organizers) ? row.organizers[0] : row.organizers;
      const tiers = (row.ticket_tiers ?? []) as AttendeeTicketTier[];
      return {
        id: row.id,
        organizerId: row.organizer_id,
        title: row.title,
        category: row.category,
        tags: Array.isArray(row.tags) ? row.tags.filter((tag: unknown): tag is string => typeof tag === 'string') : [],
        ...attendeeDate(row.date),
        endDate: row.end_date ?? null,
        time: String(row.time ?? '').slice(0, 5),
        endTime: row.end_time ? String(row.end_time).slice(0, 5) : null,
        location: row.venue || 'Venue to be announced',
        address: row.city || null,
        venueLatitude: row.venue_latitude == null ? null : Number(row.venue_latitude),
        venueLongitude: row.venue_longitude == null ? null : Number(row.venue_longitude),
        organizer: organizer?.name ?? 'Event organizer',
        organizerLogo: organizer?.logo_url ?? null,
        price: tiers.length ? Math.min(...tiers.map(tier => Number(tier.price))) : 0,
        maxReservationsPerUser: Math.max(1, Number(row.max_reservations_per_user) || 1),
        attending: `${tiers.reduce((sum, tier) => sum + Number(tier.sold || 0), 0)} tickets sold`,
        imagePosition: '50% 50%',
        tint: palette[index % palette.length],
        image: row.cover_image || undefined,
        description: row.description,
        refundPolicy: row.refund_policy,
        entryPolicy: row.entry_policy,
        termsAndConditions: row.terms_and_conditions,
        ticketTiers: tiers,
      };
    });
    const organizerMap = new Map<string, AttendeeOrganizer>();
    for (const event of mapped) {
      const source = rows.find(row => row.id === event.id)?.organizers;
      const organizer = Array.isArray(source) ? source[0] : source;
      if (!organizer || organizerMap.has(organizer.id)) continue;
      organizerMap.set(organizer.id, {
        id: organizer.id,
        name: organizer.name,
        events: `${mapped.filter(item => item.organizerId === organizer.id).length} events`,
        color: palette[organizerMap.size % palette.length],
        logo: organizer.logo_url,
        description: organizer.description,
        city: organizer.city,
      });
    }
    setEvents(mapped);
    setOrganizers([...organizerMap.values()]);
    setLoading(false);
  };

  useEffect(() => { void refresh(); }, []);
  const favoriteEventIds = useMemo(() => {
    const ids = (profile?.preferences as Record<string, unknown> | null)?.attendee_saved_event_ids;
    return Array.isArray(ids) ? ids.filter((id): id is string => typeof id === 'string') : [];
  }, [profile?.id, profile?.preferences]);

  useEffect(() => {
    let active = true;
    if (!user) { setFollowedOrganizerIds([]); return; }
    void supabase.from('organizer_followers').select('organizer_id').eq('user_id', user.id).then(({ data }) => {
      if (active) setFollowedOrganizerIds((data ?? []).map(row => row.organizer_id));
    });
    return () => { active = false; };
  }, [user?.id]);

  const refreshOrders = useCallback(async () => {
    if (!user?.id) { setOrders([]); setOrderLoading(false); return; }
    setOrderLoading(true);
    const { data, error: orderError } = await supabase.from('orders')
      .select('id, event_id, status, subtotal, service_fee, total, payment_method, created_at, events(title, date, end_date, time, end_time, venue, city, cover_image), order_items(quantity, ticket_tier_id, ticket_tiers(name)), tickets(id, qr_code, status, holder_name, holder_email, created_at, ticket_tiers(name))')
      .eq('customer_id', user.id)
      .order('created_at', { ascending: false });
    if (orderError) setError('Your orders could not be loaded from QPassa.');
    const mapped = ((data ?? []) as any[]).map((row): AttendeeOrder => {
      const event = Array.isArray(row.events) ? row.events[0] : row.events;
      const items = row.order_items ?? [];
      const firstItem = items[0];
      const tier = Array.isArray(firstItem?.ticket_tiers) ? firstItem.ticket_tiers[0] : firstItem?.ticket_tiers;
      const tickets = (row.tickets ?? []).map((ticket: any): AttendeeTicket => ({
        id: ticket.id,
        qr_code: ticket.qr_code,
        status: ticket.status,
        holder_name: ticket.holder_name,
        holder_email: ticket.holder_email,
        created_at: ticket.created_at,
        tier: Array.isArray(ticket.ticket_tiers) ? ticket.ticket_tiers[0]?.name ?? '' : ticket.ticket_tiers?.name ?? '',
      }));
      return {
        id: row.id,
        event_id: row.event_id,
        status: row.status,
        subtotal: Number(row.subtotal ?? 0),
        service_fee: Number(row.service_fee ?? 0),
        total: Number(row.total ?? 0),
        payment_method: row.payment_method,
        created_at: row.created_at,
        title: event?.title ?? 'Event',
        date: event?.date ? attendeeDate(event.date).date : '',
        eventStartDate: event?.date ?? '',
        endDate: event?.end_date ?? null,
        time: String(event?.time ?? '').slice(0, 5),
        endTime: event?.end_time ? String(event.end_time).slice(0, 5) : null,
        location: event?.venue || 'Venue to be announced',
        image: event?.cover_image || undefined,
        quantity: items.reduce((sum: number, item: any) => sum + Number(item.quantity || 0), 0),
        tier: tier?.name ?? 'Ticket',
        tickets,
      };
    });
    setOrders(mapped);
    setOrderLoading(false);
  }, [user?.id]);

  useEffect(() => { void refreshOrders(); }, [refreshOrders]);

  const toggleFavorite = async (eventId: string) => {
    if (!user || !profile) { requestSignIn(); return; }
    const next = favoriteEventIds.includes(eventId)
      ? favoriteEventIds.filter(id => id !== eventId)
      : [...favoriteEventIds, eventId];
    const preferences = { ...(profile.preferences ?? {}), attendee_saved_event_ids: next } as Record<string, unknown>;
    const { error: updateError } = await supabase.from('profiles').update({ preferences }).eq('id', user.id);
    if (updateError) throw updateError;
    await refreshProfile();
  };

  const toggleFollow = async (organizerId: string) => {
    if (!user) { requestSignIn(); return; }
    if (followedOrganizerIds.includes(organizerId)) {
      const { error: deleteError } = await supabase.from('organizer_followers').delete().eq('user_id', user.id).eq('organizer_id', organizerId);
      if (deleteError) throw deleteError;
      setFollowedOrganizerIds(current => current.filter(id => id !== organizerId));
    } else {
      const { error: insertError } = await supabase.from('organizer_followers').insert({ user_id: user.id, organizer_id: organizerId });
      if (insertError) throw insertError;
      setFollowedOrganizerIds(current => [...current, organizerId]);
    }
  };

  return <DataContext.Provider value={{ events, organizers, favoriteEventIds, followedOrganizerIds, orders, orderLoading, loading, error, refresh, refreshOrders, toggleFavorite, toggleFollow }}>{children}</DataContext.Provider>;
}

export function useAttendeeData() {
  const value = useContext(DataContext);
  if (!value) throw new Error('useAttendeeData must be used inside AttendeeDataProvider');
  return value;
}
