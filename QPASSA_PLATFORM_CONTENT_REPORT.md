# QPassa Platform Report

**Purpose:** Source brief for generating QPassa's About page, Terms of Use, and Privacy Notice with ChatGPT.  
**Prepared:** 28 November 2026  
**Evidence base:** Current application source and checked-in Supabase migration definitions in this repository.

## How to use this report

This report records product behavior visible in source code. It does not establish what is deployed, enabled in production, or legally approved. Database migration files show intended database behavior, not proof that those migrations are live. Confirm all open items in Section 10 with the platform owner before publishing legal text.

Use verified facts below for drafting. Do not invent the legal company name, jurisdiction, support contacts, retention periods, data location, age limits, refund promises, or payment methods. Treat the current `/terms` and `/privacy` pages as short placeholder notices, not complete governing documents. Earlier launch reports in the repository describe an older attendee journey and should not override the current attendee source and migration 099.

## 1. Product overview

QPassa is an event discovery and ticketing platform. Its attendee experience helps people discover published events, view event and organiser information, reserve eligible free tickets, and access issued tickets in an account. The platform also has separate workspaces for event organisers, assigned ticket agents, and platform administrators.

The repository positions the public product around events in Burundi. The site metadata says “Discover, book, and experience events in Burundi”; ticket prices are formatted in Burundian francs (BIF), and schema defaults use Bujumbura. This does not establish that the service is limited to Burundi or identify the legal entity operating it.

### Verified product boundary

- Public visitors can browse published events and organiser profiles without first signing in.
- Sign-in supports email/password and Google OAuth through Supabase Auth. Account features require sign-in.
- The attendee checkout currently reserves **zero-price tickets only**. Paid ticket tiers may be displayed, but attendee checkout says paid tickets are not available yet. The free-ticket database function rejects a tier with a non-zero price.
- A separate assigned-agent sales workflow exists in internal dashboard/backend source. It records agent-led sales and ticket issuance; this does not mean public attendee checkout currently supports paid purchases. Availability and operational process must be confirmed before describing this channel publicly.
- QPassa listings and event details are organiser-provided. The existing attendee legal page tells users to contact the organiser about event arrangements and changes.

## 2. Application surfaces and roles

The root application routes ordinary public paths to the attendee marketplace. Paths beginning `/dashboard`, `/agent-dashboard`, `/admin-dashboard`, and `/agent-ticket` load the internal role-based application. These are separate experiences in one repository and share Supabase-backed identity/data services.

| Audience | Source-visible functions |
|---|---|
| Public visitor | Discover and search events; filter the catalogue by category, date, price, venue, time, and saved status; view event details, venue map, and organiser pages. |
| Attendee account | Edit name and phone; save events; follow organisers; view orders and issued tickets; show ticket QR codes and status. |
| Organiser / organiser team | Create and manage events; configure ticket tiers, prices, inventory and event details; see orders/customers; manage event settings and workspace operations. Some team, analytics, finance, payout, and refund capabilities are role- or launch-flag-dependent. |
| Assigned ticket agent | View assignments and invitations; record sales against assigned events; access sale and commission records; use ticket validation/check-in tools. The actual sales/payment operating rules and availability need confirmation. |
| Platform administrator | Platform-level controls for organiser/event oversight, settings, users, operations, and reporting. Administrative access is separate from ordinary attendee access. |

## 3. Attendee experience

### Discovery and event information

Event records include title, category, description, date and time, venue, city, optional venue coordinates, cover image, capacity, status, tags, and ticket tiers. Public pages show event descriptions, category, date/time, venue, organiser identity, ticket prices/availability, and a Google Maps embed/directions link. Visitors can browse an organiser directory and organiser event pages.

Organisers can store event-specific refund policy, entry policy, and terms and conditions in the database and dashboard. The attendee event page reviewed here does not currently surface those fields. Do not claim that attendees always see or accept event-specific legal terms until the public event UI is checked and this behavior is confirmed.

### Free ticket reservation and issued tickets

- An attendee must be signed in to reserve free tickets.
- The booking form collects the lead attendee's name and email; phone is optional in the attendee flow.
- The server-side free-ticket function limits the requested quantity to 1–6, validates that the event is published and ongoing, verifies the ticket tier costs zero, checks expiry and inventory, and then creates a confirmed zero-total order and valid tickets.
- Ticket tiers can have a group size, so the number of issued tickets can be greater than the requested reservation quantity.
- The order and tickets are associated with the signed-in account. Attendees can view the order, ticket holder details, status, and QR code. Source defines ticket statuses including valid, used, and cancelled; event staff use a separate check-in workflow.
- No real payment is taken by the attendee free-ticket checkout.

### Account preferences

The attendee profile stores full name, email, phone, avatar/profile image, role, and profile preferences. Saved event IDs are stored in profile preferences. Organiser follows are stored as account-linked organiser follower records. The profile has an event-recommendations preference toggle, but a recommendation engine or how that preference is used is not established by the reviewed attendee source.

## 4. Organiser and agent operations

The organiser workspace supports event setup and management, event categories, ticket tiers, inventory, orders, customer/attendee records, workspace settings, and financial/activity sections. The database model also supports organiser profiles, verification, team membership/roles, subscriptions, agent invitations/assignments, event policies, and order/ticket records.

Agent assignment records can scope an agent to events and ticket tiers, with dates, status, sales limits, ticket limits, and commission rates. Current migrations include a backend-only agent sale function and close legacy direct attendee/organiser paid-ticket issuance paths. The current public attendee app does not expose the earlier public agent-selection flow. Therefore public copy should not promise a particular way to buy paid tickets until product owners confirm the live customer journey.

The schema includes subscription tier names (`free`, `starter`, `pro`, `enterprise`), transaction and withdrawal records, payment-method fields, and refund-related records. Those database fields alone do not establish current pricing, supported payment processing, payout availability, or a refund entitlement. A launch flag currently disables organiser refund-request navigation in the source (`FEATURES.refunds: false`).

## 5. Information handled by the platform

The following data categories are visible in the reviewed source/schema. This is a data inventory, not a statement of the platform's legal basis, retention period, or sharing policy.

| Data group | Examples in source | User/context |
|---|---|---|
| Authentication/account | Auth user ID, email, sign-in identity; profile name, phone, avatar, role and creation time | Attendees, organisers, team members, agents and administrators |
| Attendee preferences | Saved event IDs; followed organiser IDs; event-recommendation preference | Signed-in attendees |
| Event and organiser content | Event title, category, description, date/time, venue/city, coordinates, image, policies, ticket tiers; organiser name, bio, logo, website and contact details | Public listings and organiser workspaces |
| Booking and ticket data | Event/tier IDs, quantity, order status and totals, holder name/email/phone, ticket ID/QR reference/status, timestamps | Attendees and authorised event operations |
| Customer and sales operations | Customer name/email/phone, order history/totals, agent assignment, sale/payment status, commissions and transaction records | Organisers, assigned agents and administrators subject to access controls |
| Organisation administration | Organisation email, country/address, verification data, team membership and role permissions | Organisers and administrators |
| Browser preferences | Theme choice in local storage; consent preferences in the separate internal app's local storage | Browser/device |

Organiser and agent workspaces are designed to expose some order, customer, ticket-holder, and sales information to authorised operational users. The report does not verify production RLS policies or who can access a particular record in the live database.

## 6. Service providers and integrations visible in source

- **Supabase:** Auth, database reads/writes, storage/backend RPCs, and Edge Function endpoints are used by the application. Hosting region, contract terms, retention, and production configuration are not established here.
- **Google OAuth:** Offered as a sign-in option.
- **Google Maps:** Event venue maps are embedded from Google Maps; directions open Google Maps.
- **Resend:** The ticket email Edge Function uses the Resend API when configured. Ticket PDFs and recipient email addresses are involved. Whether production email credentials and a verified sender are configured is unknown.
- **Google Analytics and Meta Pixel:** Consent-gated loader code and platform settings exist in the internal application. The public attendee application is mounted through a separate entry point and does not use that consent/tracking module in the reviewed source. Do not state that the public site uses—or does not use—analytics until the deployed paths and tags are checked.
- **WhatsApp/social links:** The platform can show configured social/contact links and open external services. Their actual settings are deployment-dependent.

## 7. Current public About, Terms, Privacy, and support content

The attendee app has `/about`, `/terms`, `/privacy`, `/help`, and `/contact` routes. Terms and privacy links appear in the app menu/footer and sign-in modal. The current About page describes event discovery and organiser connections. Contact details are loaded from public platform settings; event-specific questions are directed to the event organiser.

The current Terms page is a short attendee notice covering organiser-provided listings, free-only booking, valid QPassa tickets, account access, and where to direct questions. The current Privacy Notice briefly mentions account details, saved events/follows, orders/tickets/QR references, event information, and contact. These pages do not provide a complete platform-wide agreement or privacy disclosure for organisers, agents, admins, analytics, email delivery, retention, data rights, or jurisdiction.

There is one user-facing mismatch to resolve: Help/FAQ copy says ticket purchases are handled by authorised event agents, while the attendee checkout supports free tickets only and does not show the old agent-selection flow. The updated public terms should not repeat the conflicting statement without an owner-approved paid-ticket journey.

## 8. Safe About-page claims

Claims supported by source:

- QPassa helps people discover events and connect with organisers.
- Visitors can browse published events and organiser profiles.
- Signed-in attendees can save events and organisers, reserve eligible free tickets, and access issued tickets.
- Organisers have tools to publish/manage event information and ticket inventory.
- The product is positioned around Burundi events; confirm geographic availability before saying “only in Burundi” or “available throughout Burundi.”

Do not invent a founding story, founding date, founder names, user/event counts, “largest platform” claims, partnerships, guarantees, platform licence/accreditation, service coverage, or paid-ticket availability.

## 9. Topics the future Terms draft should address

The platform owner/legal reviewer should decide language for account eligibility and security; acceptable use; event/organiser content and accuracy; QPassa's role versus the organiser's role; free reservations and capacity; ticket issuance, QR validation and entry; event changes/cancellation/postponement; ticket transfer/resale; refunds and chargebacks; any organiser or agent sales; fees, currency, taxes and subscriptions; intellectual property/content licences; suspension/termination; service availability; liability/disclaimers; complaints and dispute resolution; governing law; and contact/notice procedures.

Do not create a refund promise from the database defaults. Refund/entry conditions may be organiser/event-specific, and the attendee page currently does not show those fields. Confirm the actual user-facing display and operational procedure.

## 10. Facts the platform owner must supply before legal publication

1. Legal operating entity's registered name, registration jurisdiction/number, registered address, and whether “QPassa” is a trading name.
2. Governing law, courts or other dispute process, and any mandatory consumer rights that apply.
3. Minimum user age and rules for minors/guardian consent.
4. Whether QPassa acts only as a listing/technology provider or as ticket seller, agent, merchant of record, or payment intermediary in each sales channel.
5. Confirmed paid-ticket route, accepted payment methods, currencies, service fees, and the party that receives attendee funds. Current public attendee checkout is free-only.
6. Refund, cancellation, postponed-event, no-show, and ticket-transfer policy, including who decides and who issues refunds.
7. Exact current support email, phone, WhatsApp, postal address, response process, and privacy/data-request contact. Contact values are configurable and can be blank or defaults in source.
8. Account closure, data access/correction/deletion process, retention schedules for profiles, orders, financial records, tickets, logs, and backups.
9. Supabase and Resend production configuration, hosting/processing countries, subprocessors, international transfer safeguards, and incident contact/process.
10. Whether Google Analytics/Meta Pixel run on public attendee routes in production; actual consent/banner categories and how consent can be changed or withdrawn.
11. Whether organiser-provided event terms, refund policy and entry policy are shown to attendees, and how acceptance is recorded.
12. Organiser subscriptions/pricing and any platform/agent fees that are actually active.

## 11. Prompt brief for ChatGPT

When using this report, ask ChatGPT to draft three separate documents: (1) About QPassa, (2) attendee/organiser Terms of Use, and (3) Privacy Notice. Instruct it to:

- use only Section 1–8 as verified product facts;
- treat Section 10 as questions/placeholders, never fill them in by guessing;
- distinguish free self-service attendee reservations from any separate agent sales channel;
- avoid claiming that QPassa processes attendee payments for the current attendee checkout;
- explain that organisers supply event information and their published event rules may apply, without inventing refund or entry rights;
- distinguish attendee, organiser, agent and administrator data/workspaces;
- describe Google Maps, Supabase, Resend, and any analytics only to the extent confirmed by the owner;
- mark unresolved factual/legal questions clearly for owner review, and avoid presenting the draft as approved legal advice.

## 12. Source references reviewed

- Application routing and split entry: `src/main.tsx`, `src/attendee-main.tsx`, `src/App.tsx`, `attendee-platform/src/app/routes.tsx`.
- Attendee marketplace, event details, free checkout and static legal pages: `attendee-platform/src/app/pages.tsx`, `attendee-platform/src/app/data.tsx`, `attendee-platform/src/app/account.tsx`, `attendee-platform/src/app/attendee.tsx`, `attendee-platform/src/app/sign-in.tsx`.
- Authentication and data models: `src/context/AuthContext.tsx`, `src/lib/types.ts`.
- Organiser/agent/admin workspaces: `src/pages/OrganizerDashboardPage.tsx`, `src/pages/AgentDashboardPage.tsx`, `src/pages/AdminDashboardPage.tsx`, `src/pages/CheckInPage.tsx`.
- Consent/tracking and ticket email: `src/lib/cookies.ts`, `src/lib/consentedTracking.ts`, `src/App.tsx`, `src/lib/ticketEmail.ts`, `supabase/functions/server/index.tsx`.
- Schema and current checkout/terms/contact definitions: `supabase/migrations/001_tiketi_schema.sql`, `077_consent_gated_tracking_settings.sql`, `087_event_terms_and_conditions.sql`, `098_agent_only_mvp_backend_close.sql`, `099_free_ticket_checkout_only.sql`, `100_organization_contact_details.sql`.
- Historical product reports exist at `QPASSA_MVP_IMPLEMENTATION_REPORT.md` and `QPASSA_MVP_LAUNCH_PLAN.md`; they predate the current attendee checkout experience and must be treated as historical context.
