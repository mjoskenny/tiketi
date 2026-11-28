import { createBrowserRouter } from 'react-router';
import { ProfilePage } from './attendee';
import { OrdersPage, OrderDetailPage, TicketsPage, TicketPage, NotificationsPage, SavedPage, HelpPage, ContactPage, AboutPage, OrganizerPage } from './account';
import {
  DiscoverPage,
  EventsPage,
  EventPage,
  NotFoundPage,
  OrganizersPage,
  SiteLayout,
  LegalPage,
} from './pages';

export const router = createBrowserRouter([
  {
    path: '/',
    Component: SiteLayout,
    children: [
      { index: true, Component: DiscoverPage },
      { path: 'events', Component: EventsPage },
      { path: 'events/:eventId', Component: EventPage },
      { path: 'organizers', Component: OrganizersPage },
      { path: 'organizers/:organizerName', Component: OrganizerPage },
      { path: 'profile', Component: ProfilePage },
      { path: 'orders', Component: OrdersPage },
      { path: 'orders/:orderId', Component: OrderDetailPage },
      { path: 'notifications', Component: NotificationsPage },
      { path: 'tickets', Component: TicketsPage },
      { path: 'tickets/:orderId/:ticketNumber', Component: TicketPage },
      { path: 'saved', Component: SavedPage },
      { path: 'help', Component: HelpPage },
      { path: 'contact', Component: ContactPage },
      { path: 'about', Component: AboutPage },
      { path: 'privacy', element: <LegalPage kind="privacy" /> },
      { path: 'terms', element: <LegalPage kind="terms" /> },
      { path: '*', Component: NotFoundPage },
    ],
  },
]);
