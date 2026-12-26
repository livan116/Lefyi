# Lefyi — Product Requirements, Architecture & Codex Implementation Brief

**Brand:** Lefyi (L-E-F-Y-I; pronounced “Lefi”)  
**Version:** 1.0 · 26 December 2026  
**Product:** Mobile-first, multi-tenant study hall management SaaS for India, with a responsive web app and public website  
**Audience:** Codex as implementation agent, founder, engineers, designers and testers  
**Status:** Approved direction from founder; proposed business limits, pricing and technical defaults require validation. This is a specification, not application source code.

---

## 1. Instructions to Codex (read this first)

You are the lead product engineer building Lefyi from end to end. Treat this document as the product and engineering contract, not permission to fabricate successful integrations, deploy to production, register a domain, buy services, publish app-store listings, or move money.

### Build approach

1. Inspect the existing repository, its README, lockfiles, environment, existing code and any AGENTS.md instructions before changing anything. Preserve valid existing work. If starting from an empty repository, scaffold the architecture described here.
2. Start with the **Flutter Android/iOS mobile application**, then reuse its adaptive authenticated experience on tablets and Flutter Web. A real backend and database support the app from its first functional milestone. Build the public marketing website and web checkout as the next commercial milestone; finish all surfaces in this roadmap. Do not build a throwaway mock-only app as the product.
3. Create an implementation checklist in the repo (e.g., `IMPLEMENTATION_STATUS.md`), with milestones, acceptance criteria and tracked unresolved items; update it at the end of every milestone. Record meaningful architectural decisions in short ADRs. Maintain documentation, schema migrations and test fixtures alongside changes.
4. Implement one end-to-end vertical slice at a time: DB constraint/migration → domain use case → permission checks/API → Flutter screen → automated tests → verified user flow. Do not claim a module is complete simply because its UI exists.
5. Use compatible, stable, supported dependency versions; consult current official documentation before implementation. Pin versions and commit lockfiles. Avoid unnecessary packages, generated abstractions and framework churn. Use the existing package manager/tooling where reasonable.
6. Resolve routine errors autonomously: reproduce, inspect logs, identify root cause, patch, rerun checks, and document consequential decisions. Do not delete tests, hide failed checks, disable auth/RLS/validation, add unsafe workarounds or manufacture passing output.
7. Ask the founder only for decisions not safely inferable (identity/merchant accounts, country/legal policy, live secrets, domain ownership, app registration, real payment flows, production deployment, branding approval), or when blocked after reasonable attempts. Proceed using local fixtures, sandbox adapters and explicit defaults where safe. Never place real payment orders or deploy to production without authorization.
8. Provide a reproducible local setup, sensible demo data, supported platform instructions and a clear status report after each slice. Treat planned features as planned—not implemented. Record skipped platform tests and actual reasons.
9. Keep source code simple, readable, testable and maintainable. Favor named use cases, explicit data models and small cohesive functions. Code only when Codex is implementing this brief; this brief itself intentionally contains no application implementation code.

### Starting priorities

- Deliver the core owner/staff and student mobile app first.
- Deliver the business-critical paths: sign in, tenant isolation, seats/shifts, admissions, memberships, payments, attendance and owner dashboard.
- Then deliver growth workflows, website and purchasing, desktop/web parity, student engagement and advanced features in staged releases.
- Each release must be usable by pilot customers and secure; do not enable unsafe incomplete functionality in production.

### Product definition of done

A feature is done only when its UI, server validation, authorization, persistence, business rules, failure states, audit where applicable, accessibility, regression tests and acceptance criteria are complete. Any external dependency without credentials must use an explicitly labelled test adapter; it is not a live integration.

---

## 2. Vision, audience and commercial proposition

**Positioning:** Lefyi is the operating system for study spaces. Help owners fill seats, collect fees, reduce manual work, retain students and make better business decisions. Help students find and use productive study spaces with convenience and transparency.

**Brand promise:** Manage smarter. Study better. Grow together.

**North-star outcome:** More paid, occupied seat-hours at participating halls, with reliable payments and improved student experience. Avoid promising specific financial outcomes.

Initial market: privately operated reading rooms and paid study halls in India. Currency INR, localized amounts and Asia/Kolkata default time zone (configurable per branch). Typical customer is a small business owner who manages a hall on a phone; some will use a desktop at reception. Students may be preparing for exams. Traditional book borrowing/cataloguing is out of scope initially.

### Surfaces

| Surface | Users | Purpose |
|---|---|---|
| Flutter mobile app, Android and iOS | Owners, managers, staff, students | Primary experience, daily operations, management, student self-service |
| Flutter tablet app / adaptive authenticated web | Same roles | Wide tables, seating diagrams, analytics, bulk actions and operations |
| Public website, responsive | Prospective owners/students | Value proposition, demo, plans, account creation, checkout and sign-in |
| Kiosk mode (tablet/web) | Authorized hall/kiosk devices | Check-in/out, registration QR, limited operation without staff privileges |
| Platform admin, protected web routes | Lefyi support/operations | Tenant lifecycle, plan configuration, service health, billing and audit |
| Discovery marketplace (later) | Students, halls | Search, compare, reservations and reviews, genuine live availability |

One Flutter codebase for the authenticated role-based experience. Responsive layouts adapt to usable width rather than assuming that all devices are phones. Public marketing routes are separately rendered for search discoverability and speed. Reuse backend APIs, design tokens, terminology and behavior across surfaces. Do not use a website inside a WebView as a substitute for a native app.

### Differentiation

Baseline parity: students, visual seats, shifts, QR registration, memberships, fees, attendance, reports, notifications, branches, permissions and exports.

Lefyi differentiators to validate in pilots: future-dated capacity planner, waiting-list automation, inquiry-to-admission CRM, cash/UPI reconciliation, transparent membership freezes and opt-in temporary release, service tickets/renewal follow-ups, import wizard, student focus analytics, revenue opportunity estimates, branded online admissions, and eventually the marketplace. Competitor feature gaps are hypotheses, not verified claims. Do not market Lefyi as unquestionably superior without evidence.

---

## 3. Recommended technology and architecture

Founder selected **Flutter/Dart** for mobile. Backend and marketing technologies below are recommended defaults; if existing code has a sound equivalent, retain it with an ADR rather than replatforming gratuitously.

| Layer | Recommended choice | Reason |
|---|---|---|
| App | Flutter stable SDK, Dart, Material 3, adaptive layouts | Android/iOS/tablet and authenticated web with one shared codebase |
| App data/state | Riverpod (one state-management approach), typed DTOs, repository boundary, go_router | Explicit state, navigation, dependency injection and testability |
| App networking | Dio or equivalent typed HTTP client, bounded timeouts, cancellation, interceptors; secure storage for native credentials | Reliable API integration, no duplicated error handling |
| Public website | Next.js + TypeScript, semantic accessible HTML/CSS, static/server rendering where useful | Fast, search-friendly public pages and accessible checkout; aligns with founder's React background |
| Backend | Node.js LTS + NestJS/TypeScript, REST JSON under /api/v1, OpenAPI | Clear modules, validation, well-defined contracts and readily available engineering skills |
| Database | Managed PostgreSQL, Prisma for ordinary persistence and reviewed SQL migrations for constraints/indexes | Relational integrity, transactions, financial reporting, overlapping reservation prevention |
| Authentication | Managed OIDC provider with MFA support (default Auth0 or compatible provider after cost/region review) | Avoid inventing authentication/token cryptography; native Authorization Code + PKCE, secure web session |
| Async processing | PostgreSQL transactional outbox + dedicated worker; retry policies; optional Redis/BullMQ later if measured demand | Durable events without premature infrastructure complexity |
| Files | Private S3-compatible object storage, server-authorized signed URLs, lifecycle policy | Receipts, optional documents, hall images, exports |
| Payments | Razorpay sandbox adapter initially for India; provider adapter abstraction | Hosted payment experience, verified events; registration/merchant approval required |
| Notifications | Email adapter, FCM/APNs via supported Flutter integration, WhatsApp Business API adapter after approved templates and opt-in | Transactional reminders without sending duplicate or unapproved messages |
| Observability | Structured logs, error tracker, OpenTelemetry-compatible tracing and metrics; redact PII | Detect issues and attribute failure safely |
| Delivery | Docker for backend/worker/site, managed database, CI, Git, separate dev/staging/prod; Android/iOS build pipelines | Reproducibility and safe releases |

Do not introduce Kubernetes, Kafka, microservices, event sourcing, a custom identity system, multiple ORMs, multiple state libraries, generic repositories for every table, or AI by default. Use a modular monolith; scale individual stateless API/worker replicas before splitting services. Implement a service interface for external integrations; use test adapters only in non-production or explicitly marked demo tenants.

### Logical system view

- Native Flutter (Android/iOS/tablet) and Flutter Web → API gateway/reverse proxy → NestJS API.
- Public Next.js website → same API for public inquiry, account setup, pricing and verified checkout.
- Auth provider handles identity; API resolves tenant memberships and role/branch authorization from its own database.
- API → PostgreSQL (system of record), private object storage, payment checkout initialization.
- Provider webhooks → dedicated authenticated webhook endpoints → event inbox → transactional processing/outbox.
- Worker consumes outbox → notification, PDF receipt, report/export, expiry, reminder and reconciliation jobs, with retry and idempotency.
- Realtime seat/attendance updates, if enabled, use authenticated tenant/branch scoped SSE or websocket invalidation. Clients refetch authoritative state; polling fallback. Never depend on live sockets for correctness.
- CDN caches only public assets and explicitly public data. Private responses do not leak across accounts/tenants.

### Repository structure (suggested)

- `apps/mobile/` — Flutter app (adaptive Android/iOS/Web), generated API models where useful, integration tests.
  - `lib/app/` startup, routes, role guards and theme.
  - `lib/core/` typed networking, auth/session, errors, permissions presentation, formatting, analytics, secure storage.
  - `lib/features/<feature>/` presentation (pages/widgets/controllers), application use cases where warranted, domain models/rules where they add value, data/repositories. Keep simple CRUD lean rather than forcing four files for every action.
  - `lib/shared/` reusable design widgets, dates, money, empty/error/loading states, charts and responsive scaffolds.
  - `test/`, `integration_test/`, platform configuration and localization ARB files.
- `apps/api/` — NestJS modules: identity, organizations, branches, members, seats, plans, bookings, attendance, billing, payments, CRM, notifications, facilities, reporting, tickets, marketplace, admin, audit. Controller → service/use case → repository/DB, DTO validation, shared auth context.
- `apps/worker/` — scheduled jobs and outbox dispatcher, using the same domain use cases and DB transaction contract.
- `apps/website/` — public Next.js pages, pricing, signup/checkout, public branch booking pages and sign-in links. No duplicate business rules.
- `packages/contracts/` — versioned OpenAPI contract and generated typed clients; do not force TypeScript types into Dart.
- `packages/server-shared/` — small genuinely shared server packages (DB client, domain event contracts, validation utilities).
- `docs/` — this brief, ADRs, threat model, schema/ERD, API conventions, role matrix, onboarding, operational runbook, test plan.
- `infra/` — local compose, infrastructure config, CI/deploy templates. Use .env.example, never live secret values.

### Data model conventions

UUID/ULID-style opaque identifiers; created/updated timestamps; row versions where updates race; tenant and branch context on appropriate tables; immutable historical snapshots; DB constraints and foreign keys. UTC timestamps, branch IANA time zones, local membership calendar dates where needed. INR money in integer paise (or exact decimal with a defined rounding policy, never binary floating point). Do not store formatted currency as source data.

All tenant business data is owned by organization_id. Branch-specific data also contains branch_id. Composite unique constraints/FKs prevent relationship crossovers. Enforce tenant authorization in app services, plus PostgreSQL RLS for sensitive tables with tested tenant context and non-bypass app role where feasible; use transaction-scoped context safely with pooled connections. Never rely on UI filtering alone. If the implementation cannot safely implement RLS, block release rather than claiming RLS protection. Admin/system jobs use separate restricted privileges and audit.

---

## 4. User roles, onboarding and authorization

A user has an identity and one or more organization memberships. Student identities may belong to multiple halls; their own membership data and permissions are separate per hall. A single selected tenant/branch is visible in the UI; switching must clear scoped caches/state.

| Operation | Platform admin | Owner | Manager | Staff/reception | Student |
|---|---|---|---|---|---|
| Create tenant / purchase SaaS | Manage/support | Own only | No | No | No |
| Configure billing, plans, roles | Platform plans only | Yes | Delegated operations only | No | No |
| Configure branch/seats/shifts | Support via approved scoped access | Yes | Assigned branches | Read / delegated tasks | Own eligible availability |
| Enroll/manage students | No by default | Yes | Assigned branches | Assigned branches | Own profile and registration |
| Record collections | No by default | Yes | Delegated | Delegated | Own payments only |
| Refund/discount approval | Platform subscription only | Yes | Threshold/delegated | Request | Own requests |
| Reporting/exports | Aggregated platform metrics | Own org/branch | Assigned branches, permission | Limited daily totals if allowed | Own history |
| Attendance, seat changes, tickets | No by default | Yes | Assigned branches | Assigned branches | Own permitted actions |
| Audit trail | Authorized platform scope | Own org | Limited assigned scope | Own actions if enabled | Own history where appropriate |

Permission model: role templates plus explicit permissions, branch scopes, amount thresholds for sensitive actions, default-deny. Enforce permissions and entitlements server-side. Support impersonation is not routine: explicit approval, reason, time-limited scope, masking and visible audit, read-only by default. Platform admin MFA and stronger verification mandatory.

### Registration/onboarding

- Owner can create an account on mobile and web, verify contact, create org, configure first branch/time zone, set seat count/layout, shifts and membership plans, invite staff, import existing students, then complete guided setup.
- Trial/free activation must work without a payment card unless policy changes. Display remaining onboarding tasks; let owners skip nonessential sections. Save incomplete progress.
- Staff join by expiring, one-time invitation linked to role and branch, with verified identity. Revocations immediately deny sensitive actions.
- Student joins via hall QR or invitation/booking link; verify identity/contact and show applicable privacy notice/terms. Staff may create a minimal profile and invite the student. Never disclose or enumerate other students.
- Sign in: email/phone as supported by provider; verified recovery, MFA for owners/admin, safe error messages, sign out from device/all devices, session management. Do not ask for unnecessary documents.
- Pending accounts, inactive/suspended staff, disabled users, expired memberships and invitation expiry have distinct states and actionable messages.

---

## 5. UX, visual identity and adaptive design system

### Brand direction

Premium, calm and approachable: a deep ink/teal interface with warm off-white surfaces and restrained gold accents. Avoid a generic crowded admin template. Business dashboards communicate actionable results; the student experience is calmer and simpler. The typography/logo should say **Lefyi**, pronounced Lefi; do not use old provisional names. No claim that lefyi.com or other domains are owned/available; verify separately.

| Token | Light theme | Usage |
|---|---|---|
| Primary / brand | #0F766E | Principal actions, active nav, highlights, links subject to contrast |
| Primary dark | #115E59 | Pressed/hover state, dark brand sections |
| Deep ink | #102A2B | Hero/background, headers, text |
| Background | #F5F7F6 | Application canvas |
| Surface | #FFFFFF | Forms, cards, dialogs |
| Text primary | #142B2A | Main copy |
| Text muted | #526764 | Metadata, secondary copy |
| Border | #D9E3E0 | Dividers/inputs |
| Accent gold | #C39546 | Select premium accent; never use as sole status cue or low-contrast text |
| Success | #16794C | Confirmed/available |
| Warning | #A15C08 | Expiring, action needed |
| Error | #B42318 | Error/overdue |
| Info | #2458A6 | Released/pending/notice |

Dark mode: deep charcoal-teal background with distinct elevated surfaces, readable pale ink and accessible primary; validate actual contrast ratios, do not just invert colors. Use the same semantics across themes. Target WCAG 2.2 AA for web and comparable mobile accessibility. Use testable contrast, readable focus states, label icons, keyboard navigation, VoiceOver/TalkBack, accessible chart data, not color-only status, semantic tables, responsive text scaling and 44–48 logical px interactive touch targets where possible.

Typography: a clean sans-serif (Inter or bundled licensed alternative, system fallback, choose a single family); 14–16 base text, 12–13 only for nonessential metadata, 20–24 section titles, 28–36 key figures where space permits. 8px-based spacing; 12–16 radius for cards, 8–12 inputs/buttons; subtle shadows with borders; avoid excess badges, gradients, decorative labels, empty filler text and animations that slow tasks. Use meaningful icons, real photos from approved assets for marketplace/public site, no copied competitor assets. Logo concept: minimal wordmark plus a simple abstract open space/path mark; do not invent a finished trademark or logo asset.

### Adaptation and navigation

Use actual available width (including split-screen) and safe areas; suggested compact <600, medium 600–1023, expanded >=1024 logical px. Test 320, 375/390, 768, 1024, 1280 and 1440 widths, landscape, text scaling and keyboard. On mobile, use bottom navigation (4–5 items) and nested routes; on larger screens navigation rail/sidebar, filter toolbar, detail panes and constrained content width. Tables become summary cards or optionally scroll with sticky key column, not tiny text. Seat editor supports pan/zoom, keyboard/list alternative and accessible labels. Inputs adapt to on-screen keyboard, safe area and orientation. Avoid horizontal overflow except purpose-built tables/seat canvases.

- Owner/staff main nav: Home, Students, Seats, Payments, More. More contains attendance, admissions, plans, reports, tickets, settings, staff, expenses, lockers, notifications.
- Student main nav: Home, My membership, Book/Discover, Study (when enabled), Profile; payments, QR card, tickets accessible in context.
- Platform admin: overview, tenants, plans/billing, usage, support, system jobs, audits.
- Use role-specific home screens; never expose platform routes in normal tenant menus. Deep links verify authorization again. Remember filters appropriately, clear them on tenant switch.

### Interaction details

- Show a clear next action and page title. Every async page includes skeleton/loading, success, zero-results, actual error, retry and offline state. Confirm destructive actions; explain consequences before renewal/freeze/refund.
- Optimistic UI only for reversible safe operations, never payment confirmation or seat reservation. After conflict display current availability and alternatives.
- Forms validate inline and server-side, preserve non-sensitive draft on transient error, prevent duplicate submit, focus error, use correct keyboard. Date and money controls show human-friendly representation without rounding underlying ledger.
- Keep primary actions reachable. Filters use mobile bottom sheets and desktop popovers, with count/reset and persistent search. Use pagination/infinite list appropriately.
- Notifications deep link to relevant screen, not a generic home. Provide quiet hours and preferences where applicable.
- Animate sparingly, honor reduced motion. Use semantic labels and textual legend for graphs/status. No fake live or growth claims.

### Key screen designs

Owner home: branch switch, today/this month filter, four core cards (collections, occupied capacity, dues, active students), revenue trend with range, upcoming renewals, new leads/waitlist, unresolved issues and a prioritized action list. Action links must open filtered working lists, not decorative charts. Today's collections split verified online/cash/manual/unmatched; revenue estimates clearly labelled. Large desktop dashboard adds branch comparison, trends and occupancy heatmap.

Reception home: today's check-ins/out, available seats by shift, quick admission/cash payment/receipt, lookup, open tickets. Low cognitive load; show permission restrictions clearly.

Student home: digital membership card and current seat/shift, next expiry/renewal, check-in/out, booking availability (when eligible), notifications and focus session summary. No public competitive ranking by default. Use encouraging copy, realistic goals, personal focus tracking separate from physical presence.

---

## 6. Functional requirements: complete feature catalog

Priorities: **P0** core launch; **P1** growth/pilot expansion; **P2** advanced; **P3** marketplace/network. Every listed feature remains in backlog even if delayed. Flags are enforced by server entitlements and rollout state.

| Module | Requirements | Priority |
|---|---|---|
| Identity/tenant | Role/branch scopes, profile, invite/revoke, onboarding, tenant switching, verified sessions, settings, audit | P0 |
| Branches | Multiple branches, opening hours, holiday/closure schedules, photo/amenities, contact, rules, room/floor configuration | P0 single; P1 multi |
| Student registry | Search, filters, bulk import/export, contact verification, documents only if justified, membership/payment/attendance history, archive/reactivate, duplicate detection | P0 |
| Seat layout | Manual grid, rooms/floors, numbers & attributes (AC/windows/socket/private cabin), availability by shift/date, fixed/floating, transfers, maintenance block, future availability, drag-drop layout builder with accessible alternate UI | P0 basic; P1 advanced |
| Schedules | Flexible shifts, timed blocks, overlap prevention not just shift ID, overnight, holidays, exceptions, capacity handling | P0 |
| Memberships | Daily/weekly/monthly/quarterly/annual/hourly/custom plans, fixed/floating entitlement, enrollment/renewal/extension, discounts, proration policy, expiry, adjustable timetable, history | P0 |
| Fees & collections | Invoices, partial payments, cash/manual UPI vs verified payments, payment link, receipts, transaction log, refunds, due reminders, cash close, reconciliation, staff-wise reporting, exceptions | P0 core; P1 reconciliation |
| Attendance | QR identity, check-in/out, manual entries, duplicate prevention, attendance history, correction requests, optional kiosk, occupancy analytics | P0/P1 kiosk |
| Owner reports | Revenue, collections, overdue, renewals, occupancy, expenses, estimated operating profit, CSV/PDF exports, branch comparisons, trend/period filters | P0/P1 |
| Expense management | Rent/utilities/salaries/internet/maintenance, categories, recurring expenses, proof upload, approval, reporting | P1 |
| Admissions CRM | Enquiry intake/QR form, preferences/budget/start, stage pipeline, follow-ups, trials, source/referral/Lost reasons, convert to membership, funnel | P1 |
| Smart waiting list | Ranked equitable eligibility matching future vacancies, priority policy, time-limited offers, consent notifications, token reservation, next candidate when expired | P1 |
| Membership freeze | Policy/eligibility, dates, requests/approvals, extension/credit calculation, overlap/renewal conflicts, temporary release opt-in | P1 |
| Temporary release & day passes | Voluntary explicit release of specific seat times, day-pass inventory, withdrawal rules, credit/benefit, no involuntary resale for absence | P1 |
| Retention & renewals | Expiring, payment pending, attendance drop and unresolved issues; actionable reminders and configurable risk indicators, no invasive scoring | P1 |
| Service tickets | AC/Wi-Fi/noise/charging/water/washroom/furniture, queue/assignment/SLA, photo (optional), status, closure confirmation, maintenance triggers | P1 |
| Staff management | Staff invites/access, attendance if appropriate, shifts/assignment, salary/expense reports, approvals, audit history | P1 |
| Lockers | Inventory, allocation periods, deposits/rent, availability, release, refund reconciliation | P1 |
| Notifications | In-app, push, email, approved WhatsApp transactional messages, opt-in/opt-out/preferences, delivery log, templates, reminders/throttling | P0 in-app; P1 external |
| Self-service | Membership QR, renewals, receipts, dues, available seats, book/transfer/freeze requests, attendance corrections, locker requests, complaints, branch closure notices | P0/P1 |
| Data migration | Secure CSV/XLSX import, mapping/preview, validations, dry-run, conflicts, progress/idempotency/rollback of import batch where safe, export | P1 (CSV in P0) |
| Focus analytics | Private manual focus timer, breaks, subject tracking, goals, streaks, heatmap, exam countdown, reports, optional accountability groups | P2 |
| Revenue optimization | Rule-based vacancy/unused shifts, renewals, day-pass opportunities, locker availability, expense changes, branch comparison; gross scenario estimates, adjustable assumptions | P2 |
| Referrals | Invite/track attribution, benefit/credit policy, anti-duplication, verified eligible admission, ledger | P2 |
| Branded branch website | Public verified hall profile, amenities/images, transparent plan/date availability, inquiry/trial request/book flow, open hours, policies and consent | P1/P2 |
| Offline & reliability | Safe cache of permitted views; idempotent queue of low-risk events only; conflict detection, reconnect/refetch, no offline financial finalization or guaranteed seat assignment | P1/P2 |
| AI business/WhatsApp assistant | Natural language read-only reporting, permission-filtered deterministic queries, message channel verification, confirmations for later writes, no direct untrusted SQL/PII exposure | P2 |
| Forecasting/integrations | Occupancy forecast with uncertainty, utility analytics, optional approved access hardware/kiosk, device enrollment and revoke, event replay | P2 |
| Marketplace | Geographical search, verified photos/amenities/reviews, budget/distance/AC/Wi-Fi/24-hour filters, real eligible capacity, trial/day-pass/monthly booking, cancellation, dispute/support, multi-hall passes later | P3 |
| Platform SaaS | Plan/entitlement catalog, trial/subscription status, checkout/renewals/receipts, quotas, usage, tenant management, support/audits, platform operational reports | P0/P1 |

### Screen inventory and navigation acceptance

Public site: Home, features/use cases (owner/staff/student), screenshots/demo, pricing with monthly/yearly toggle and transparent included/excluded costs, FAQ, contact/support/demo request, sign-up, sign-in, verify, checkout, result/pending/error, privacy, terms, refund/cancellation policy placeholders clearly labelled pending legal review. Calls to action "Start free" and "Book demo"; no unverified testimonials or inflated numbers. Search index public pages only. Use structured metadata, sitemap, canonical links and fast rendering.

Owner/staff authenticated: setup wizard, branch list and switcher, dashboard, student list/detail/create/import, memberships list/detail/renew/freeze, seat map/editor and list, shifts schedule, plan catalog, attendance, payments/invoices/receipt and daily close/reconciliation, expenses, admissions pipeline & lead detail, waitlist/offers, notifications/template settings, tickets/maintenance, lockers, reports/export, staff/roles/permissions, tenant billing/plan upgrade/cancel, preferences/security/audit, help.

Student: onboarding/join hall, home, membership detail and digital QR, schedule, available seats/booking, booking detail, dues/invoice/payment/result/receipt/history, attendance/history/correction, freeze/transfer/locker/tickets, profile/notifications/privacy, focus timer/subjects/goals/streaks, discover/filter/branch listing/reserve/review (P3). Students never create SaaS tenants or see hall finances.

Platform admin: sign in with MFA, tenant status/usage, plan catalog, billing exceptions, feature flags, notification/job health, support cases, limited scoped support access, audit, abuse reports. Distinct platform navigation; no bypass to private tenant finance or student data.

---

## 7. Business rules and lifecycle contracts

### 7.1 Seat, shift, capacity and availability (critical correctness)

Seats are physical resources, shifts are named schedules, memberships confer entitlement, reservations consume physical capacity. Never model availability as just a mutable booked Boolean. Distinguish booked, currently checked in, temporarily released, on hold, available, future vacancy, maintenance/blocked, and expired. Show local date/time zone and shift. Expiry of a member does not make a seat available before end of paid service.

- A booking is a time interval with a start inclusive/end exclusive, seat resource, branch, member, status, source and membership/hold reference. Two bookings touching at an endpoint may coexist; any overlapping active reservations on same physical seat must be rejected even if different shift IDs. Physical seats may be sold across non-overlapping shifts. Branch closures/maintenance blocks use the same capacity exclusion mechanism.
- Generate concrete scheduled intervals for recurring fixed-seat allocations within the paid term (bounded maximum period, e.g., 12 months; large batches paged). Resolve overnight shifts over local midnight as a single real interval. Store UTC instants with branch time zone. Avoid DST/time-zone errors; test alternate zones.
- Database enforces no overlapping active reservations on seat + time range (PostgreSQL range/exclusion constraint or equivalent transactionally safe invariant) with partial predicate covering holds, reservations and blocks. Use reviewed SQL migration if ORM cannot represent it. In-transaction expiry/cleanup when replacing stale holds. Do not rely on front-end check or stale cached count.
- Fixed membership reserves eligible seat across its configured dates/times. Floating member can book any eligible unreserved physical seat; MVP assigns a specific seat during booking/check-in and clearly states floating access is subject to availability. If a future sold plan guarantees floating capacity, reserve and enforce separate pool capacity transactionally before sale; do not claim a guarantee prior to implementation. For multiple simultaneous attendees, count available seat-slots accurately under lock.
- Create temporary holds with configurable short expiration (default 10 minutes), unique request idempotency key, actor, server-time expiry. Hold/confirm/release executed inside transactions, DB constraint conflicts return 409 with alternatives. UI countdown is advisory.
- Payment after expired hold: record verified payment only once; attempt reallocation under rules/owner-approved equivalent if consented, otherwise flag paid-unallocated and create refund/resolve task. Never silently allocate another student's place. Do not mark paid as a guaranteed reservation until confirmed.
- Seat transfer is atomic: validate same tenant/branch/eligibility, reserve new intervals first, release old ones together or roll back all. Change records preserve old allocation history. Do not transfer checked-in occupied seat without workflow confirmation.
- Maintenance blocks never overwrite active reservations silently; flag conflict, offer relocation/closure communication, require explicit resolution. A future-dated vacancy must account for already booked future periods.
- Seat map displays counts with same basis (per shift and date or weighted seat-time). No inflated occupancy. Queue live invalidation after commit, not before.

**Acceptance:** two concurrent clients cannot reserve the same overlapping interval. Non-overlapping shifts and adjacency succeed. Overnight collision is rejected. Expired hold reuse, paid-after-expiry, maintenance, cancellation, transfer rollback, multi-day plans, freeze/release and closure all have tests against real PostgreSQL.

### 7.2 Membership lifecycle

States: draft/awaiting payment → active → expiring (derived indicator) → expired; requested freeze → approved/scheduled → frozen → resumed; canceled/refunded where permitted. Use state transition guards; past data stays immutable. Status should reflect authoritative date and payment policy, not depend solely on cron jobs.

- Plan version stores price/paise, duration, tax treatment if applicable, eligible shifts/branch/seat category, reservation guarantees, deposit, freeze policy, cancellation and refund terms. Price changes create version for future sales, not overwrite historical contracts.
- Membership start/end local calendar dates, optional fixed reservation timestamps; define month-end rule (e.g., add calendar months using clamped day, end exclusive); show exact end to user at checkout. Renewal extends from current paid-through date when renewing early, or explicit eligible restart date after expiry. No duplicate extensions for a retry.
- Trial/day pass/hourly use precise interval. Membership activation depends on payment or approved offline/credit policy; partial payments may activate only as documented and authorized. Expired subscription denies new seat use; historical receipts still accessible.
- Freeze policy from owner configuration: max days, advance notice, minimum term, approvals, overlap limits, holiday handling, credit or extension and whether seat stays reserved. Explain fee/date/seat impact before confirm. Never reassign seat merely because absent; release requires separate explicit opt-in and disclosed conditions. Extend membership only if future inventory permits or route conflict to manual decision. Freeze only affects approved dates; preserve attendance/history.
- Temporary release records exact times, consent, withdrawal cutoff, potential credit, status and linked resale reservations. Not irrevocably assume student won't return: after resale confirm, explain replacement/return rules; do not allow unsafe withdrawal while sold. Apply benefit after qualifying resale according to policy.
- Plan downgrade/upgrade/change shift calculates clear adjustment, requires availability and approval where needed. No silent proration. Record actor, policy/version, reason, old/new dates/price and ledger entries.

### 7.3 Admissions, trial and waitlist

Enquiry lifecycle: New → Contacted → Visit scheduled → Trial scheduled/completed → Offer → Admitted / Lost / Waitlisted. Store contact consent, preferred location/shift/date/seat attributes/budget, source, owner, next follow-up, outcome. Protect personal data, deduplicate by verified identifier within tenant and allow merge review. Student invitation should not expose a lead's private info.

Waitlist rank by transparent owner-selected policy (default compatible preference then oldest eligible request; no unlawful or sensitive discrimination). Detect future vacancy after membership/reservation change or expiration; publish event after commit. Match compatible date/shift/seat criteria; do not promise capacity without hold. Select candidate and create an expiring offer/hold atomically, notify using consent, let candidate accept/decline/pay. On expiration release and notify next eligible; cap attempts, avoid spam, audit manual priority changes. Staff may pause waitlist or override with reason/permission. On conversion link existing lead, customer, invoice and seat; prevent duplicate conversion. Dashboards show follow-up due, lead conversion, wait time and source.

### 7.4 Attendance and kiosk

Use signed/rotating or opaque revocable QR proofs and server validation, branch/time membership eligibility, duplicate/idempotent entry rules. QR must not encode private data or unrestricted auth tokens. Check-in creates one active session per member/branch subject to policy; check-out only open session. Handle missed checkout with flagged correction; staff reason and approval; allow student request and audit. Kiosk device provisioning, branch scope, revocation, rate-limit, generic success response; not a full staff login. Manual entry remains available for QR/accessibility failures. No location tracking, face recognition or intrusive biometrics by default. Network outage: show limited offline state; queue only clearly labelled provisional attendance events with local encryption, server revalidation, timestamps and conflict review. Do not treat attendance duration as focused study.

### 7.5 Payments: two separate businesses, two distinct workflows

**A. Lefyi SaaS billing:** owners pay Lefyi for software subscriptions. **B. Study hall member collections:** students pay the hall for actual study space. Never mix these ledgers or represent tenant student fees as Lefyi revenue. Determine approved merchant onboarding/settlements; use direct hall merchant account or provider-supported marketplace/connected accounts only after legal/provider review; avoid routing third-party funds through an ordinary Lefyi merchant account. Do not process card data directly or store CVV/card number/UPI PIN. In-app external checkout and upgrades depend on current Apple/Google policies; until reviewed, web checkout/account sign-in is the approved default for SaaS subscriptions. Never bypass app-store rules.

- Create immutable invoice line snapshot with price/currency, tax/discount/membership dates and ownership. Invoice numbers unique per organization/fiscal policy; payment intent links verified actor/invoice/tenant/amount.
- Hosted payment provider checkout launched with server-generated order; never trust client total, "success" screen, screenshots or claimed UPI reference. Only provider verification/verified webhook finalizes online payment. Verify raw-body signature with correct secret, compare order/account/amount/currency/status, use provider payment ID uniqueness, idempotent inbox event ID, handle out-of-order events and duplicate retries. Acknowledge only after durable ingestion; process transactional update. Poll/reconcile with provider for uncertain or delayed events.
- Separate payment status (created/pending/authorized/captured/failed/refunded/part-refunded/disputed as supported) from invoice status (unpaid/partial/paid/void) and settlement status. Never mark success before verified authoritative event. Refunds append reversal entries after approved actual provider refund or recorded cash refund; preserve original transaction.
- Offline cash/manual UPI: authorized staff record evidence/reference if appropriate, flag unverified manual transfer pending reconciliation; do not claim provider verification. Staff cannot approve own exceptional refund/discount above configured policy. Daily cash close: opening float + cash entries - cash refunds/expenses/withdrawals = expected; record counted amount and variance with supervisor review; receipt generation once.
- Partial payments allocate to invoices, overpayment flagged/credit only approved policy, outstanding balance computed accurately. Race conditions handled by row locking/idempotency. Never delete ledger transactions. Use an append-only financial event/entry model for audit; formal ledger accuracy and financial reporting reviewed before launch.
- Online payment tests with provider sandbox only; test signature invalid, duplicate webhook, timeout, mismatch, multiple real payments on same invoice, refund, dispute, hold expiry, reversal and manual mismatch.
- Payment failures show actionable retry; if status is uncertain show pending and check status, not failure or duplicated charge. Receipt downloadable after valid collection, includes tax details only configured/verified; no fabricated GST compliance.

### 7.6 SaaS plan purchase and access

Default pricing for validation, not a verified commercial offer: Starter ₹0 single branch, Growth ₹299/branch/month, Business ₹599/branch/month. Annual discount/limits, number of seats/staff, messaging allowances, add-ons, tax and fees configurable from versioned plan catalog; show final checkout total and renewal terms. Do not promise unlimited cost-heavy features. Suggested growth unlocks waitlist/CRM/automation; Business unlocks advanced analytics/branding/multi-branch and AI allowance when released. Basic data access/export never arbitrarily blocked.

Web purchase: browse public features/pricing → sign up or sign in → create/select organization → choose plan and branch quantity → review price/tax/renewal terms → explicit consent → provider hosted checkout → pending verification → entitlement activated → access dashboard/app with same identity. Free plan bypasses payment. Handle canceled checkout/resume, duplicates, wrong tenant, plan change, delayed/failed renewal. Subscription states: trial/free, active, past_due, grace, canceled_at_period_end, suspended, expired; configure grace period; never silently delete data. Read-only billing/support/export during grace/expiry where appropriate. Show owners before downgrade which ongoing operations/features are affected and retain historic data. Students' valid hall memberships are separate from owner SaaS billing: define continuity/read-only fallback without abrupt surprise lockout; do not allow unauthenticated access.

Subscription management: renew/upgrade/downgrade/cancel, active/next-period plan display, invoice history, failed payment remediation, entitlements synchronized server-side and never trusted from client. Enforce feature flags and quota limits both API and worker. Platform admin can version plans and set approved overrides with audit. Store recurring mandate consent only via approved provider; no recurring capture without authority.

### 7.7 Reports and insights

Define each metric in glossary and reconcile to source. Collections = verified captured/recorded money within period minus relevant refunds, clearly distinguish gross and net, pending/unmatched excluded from verified totals. Revenue = earned according to explicit accounting policy; do not label booked amounts or cash as recognized revenue without definition. Dues = invoice outstanding totals. Occupancy = reserved eligible seat-time / sellable seat-time (exclude closures/maintenance appropriately); separately show physical check-in utilization, current availability and future reservation count. Active students deduplicated members with valid active entitlement on date. Profit estimates = defined collections/revenue less recorded operating expenses, not audited profit. Allow branch/time range and comparison period; avoid double counting overlapping shifts.

Revenue opportunity suggestions: e.g., vacant afternoon slots × configured plan price, renewal outreach potential, released capacity × day pass rate, unallocated lockers. Label as hypothetical gross opportunity, assumptions and no guaranteed demand; avoid adding overlapping opportunities. Retention follow-up suggestions based on transparent rules (expiring soon, unresolved tickets, declining attendance) with reasons; no sensitive profiling or automated decisions. Allow owner opt-out.

### 7.8 Service, assets, referrals, student experience and marketplace

Ticket lifecycle: open → assigned → in progress → resolved → closed/reopened. Category, branch/seat, description, optional attachment, severity, responsible staff, timestamps and resolution notes; students see own status, owner sees trends. Maintenance status does not silently evict a booking. Locker reservations have non-overlap interval, charge/deposit ledger link, controlled release and closure. Expenses have categories, period, amount/paise, approval, recurring schedule, evidence with permission, edits tracked. Referral credit after approved eligibility and verified admission; prevent self/duplicate abuse and reverse credits transparently if policy requires.

Focus tracking measures user-selected sessions, manual starts/pauses/stops and breaks, subjects, goals and optional streaks. Resume timer safely after backgrounding; use timestamps to compute elapsed time. Separate physical attendance from self-tracked focus. Private by default; sharing/accountability opt-in, moderation/report/block for any group; no public shame or intrusive tracking. No claim of guaranteed academic improvement.

Marketplace later: publicly listed verified branch profiles with photos/amenities/access hours/prices/terms, search filters and location permission/manual locality selection, only genuinely bookable available inventory. Use date/shift query, server authoritative hold and booking/checkout. Distinguish reviews by verified visit/admission, moderation and appeal. Marketplace payment/settlement/cancellation and dispute policies reviewed before release; no fake listings/ratings. Cross-hall pass requires contracts, capacity, settlement, refund/fraud controls and availability governance; pilot in one locality only after supply exists. Do not build marketplace upfront at the expense of core SaaS.

---

## 8. Suggested database entities & relationships

Create an ERD during implementation. These are normalized conceptual entities, not a prescription to create all tables in P0.

- **Identity & tenancy:** user, organization, organization_user, branch, branch_user_scope, role, permission, role_permission, invitation, device/session metadata, audit_event, privacy_consent. Unique membership user/org; scoped branch belongs to org.
- **Inventory:** floor/room, seat, seat_attribute, seat_layout_version, shift_template, shift_schedule_exception, branch_closure, seat_reservation (start/end, status, kind, idempotency, member/hold/block), booking_hold, maintenance_block. Unique active seat label within room/branch. Reservable intervals enforce database overlap rules.
- **Students:** student_profile (org+user when linked), emergency_contact optional, membership_plan/version, member_membership (contract snapshot), membership_transition, freeze_request, seat_release, attendance_session, attendance_correction, locker/locker_allocation.
- **Finance:** hall_invoice/line, payment_attempt/transaction, invoice_payment_allocation, refund, credit/adjustment, receipt, cash_close/entry, settlement/reconciliation_exception, expense, recurring_expense_rule, merchant_connection. Immutable source records; org/branch constraints and unique provider event/payment IDs as appropriate.
- **Growth:** enquiry, lead_activity, lead_stage_history, trial, waitlist_entry, waitlist_offer, referral, referral_credit, followup_task.
- **Operations:** ticket, ticket_activity, attachment, notification_preference, notification_template/version, notification_delivery, webhook_inbox, outbox_event, job_execution, import_batch/row_result, export_job.
- **SaaS platform:** saas_plan/version, entitlement, saas_subscription, saas_invoice, saas_payment_event and allocation, tenant_usage, feature_flag. Keep from tenant fee accounting.
- **Student/marketplace:** focus_session/subject/goal, listing/amenity/photo, review/moderation, marketplace_reservation/settlement (P2/P3 only).

Constraints/indices: primary and foreign keys, composite tenant-safe references, normalized unique verified contact as allowed, indexed org+branch+status/dates, org+student+expiry, reservation range and seat ID, invoice/pending due, payment provider/event ID, waitlist eligibility/order, audit chronological, inbox/outbox status+due time. Explain deletion/retention; soft archive master records rather than invalidating historical financial records. Avoid hard delete except authorized retention/anonymization processes.

---

## 9. API and integration design

REST API /api/v1. Use OpenAPI and generated Dart client or typed mapping, request DTOs, response schemas, server validation, standard status/error codes (400 validation, 401, 403, 404 without tenant leak, 409 conflict, 422 invalid transition, 429 rate-limit, 503 unavailable), stable machine-readable error key, user-friendly safe detail, request correlation ID. Pagination with bounded page size and stable sorting; cursor pagination for large lists; consistent filters, dates, timezone, money units. Do not expose raw ORM objects or stack traces. Server derives tenant and branch from authorized membership and selected context; route/header IDs are untrusted. Mutation idempotency keys for payments, holds, admissions, renewals, transfers, attendance and imports. Use conditional updates/row version where relevant.

Representative endpoints (route plan, not implementation code):

- Identity: /me, /me/organizations, /organizations, /branches, /invitations, /roles, /permissions.
- Students: /students, /students/{id}, /students/imports, /students/{id}/memberships; bulk operations permission-limited.
- Inventory: /branches/{id}/seats, /layouts, /shifts, /availability?date&shift, /holds, /reservations, /reservations/{id}/transfer.
- Membership: /membership-plans, /memberships, /memberships/{id}/renew, /freeze-requests, /seat-releases.
- Finance: /invoices, /payments/orders, /payments/{id}/status, /payments/manual, /refund-requests, /reconciliation, /cash-closes, /expenses, /receipts.
- Attendance/CRM: /attendance/check-in, /attendance/check-out, /attendance/corrections, /enquiries, /waitlist, /waitlist/offers, /tickets, /lockers.
- Reporting: /dashboard, /reports/occupancy, /reports/collections, /reports/renewals, /exports, /opportunities.
- Notifications/profile: /notifications, /notification-preferences, /focus-sessions, /goals, /referrals.
- Public & SaaS: /public/plans, /public/branches (published only), /public/enquiries, /saas/subscriptions, /saas/checkout, /saas/invoices; webhook handlers for approved providers, no client-controlled tenant mapping.
- Platform: /platform/tenants, /platform/plans, /platform/feature-flags, /platform/audits, /platform/job-health, /platform/support-sessions.

Actual names may be refined; avoid exposing arbitrary generic updates that bypass state transition invariants. Rate-limit public and authenticated endpoints independently. Use explicit webhook endpoints, not middleware that changes raw bytes before signature validation. Use transactional outbox for notifications/events; unique event id per consumer; backoff with jitter, bounded attempts, dead-letter/retry review; jobs idempotent and authorization-aware. Schedules renewals/expiries/hold cleanup/waitlist/notifications/reconciliation/cash reports/retention by branch local time. Handle duplicate scheduler instances with locking. Worker processing must not occur before successful business transaction.

---

## 10. Security, privacy and safety requirements

Use OWASP ASVS as a verification checklist (target relevant Level 2 controls for a multi-tenant app handling payments/PII, not a certification claim). Threat model assets and flows before implementation; record abuse cases including cross-tenant IDOR, account takeover, staff fraud, fake payment events, replay, race/overbooking, upload malware, secrets leakage, notification privacy, import injection, marketplace abuse, and privilege escalation.

### Authentication and authorization

- Use maintained identity provider/OIDC client; native system browser authorization code + PKCE, verified redirect links, state/nonce handling via SDK. Short-lived access tokens; refresh/session lifecycle, revocation, rate-limited recovery; no raw credentials stored in app. Native credentials in platform Keychain/Keystore-backed secure storage. Never put tokens in URLs, logs, analytics or plaintext local prefs.
- Web: same-site reverse-proxied backend secure server session via HttpOnly, Secure, SameSite cookie; CSRF token/origin checks on mutating cookie requests, session rotation on authentication/privilege change. Use separate backend session exchange and server-held refresh token strategy; Flutter Web does not put long-lived tokens into localStorage. Public Next.js site uses same authorized API/session flow. Native API bearer tokens validated by issuer/audience/expiry/signature/rotation. Session/token mechanism designed and tested for each surface; no insecure fallback.
- MFA/re-authentication for owner/security-sensitive actions and platform admins; least privilege and deny-by-default, server-owned permissions, identity verification for invites, safe logout and multi-device revocation. Verify tenant and branch on every route, object, relation, realtime subscription, file download, export, scheduled job and report. Prevent IDOR; never trust tenant headers or UI flags.
- No auth bypasses, broad admin defaults, public database access, permissive CORS credentials, insecure test mode in production. Dev seed users isolated and clearly marked. Do not implement account passwords locally unless justified; if unavoidable use reputable maintained password hashing/auth libraries and review separately.

### Data, API and infrastructure

- HTTPS everywhere, managed TLS, HSTS appropriately, secret manager per environment, least-privilege DB/object storage/worker roles, encrypted traffic/storage/backups where supported, no .env secrets in VCS, no public buckets. Rotate secrets, verify dependency provenance, update promptly, scan code/dependencies/container/secret history. Document restore and incident procedure.
- Validate inputs using schema/allowlists; bound search/list sizes, file sizes and concurrent operations; parameterize DB access, no untrusted raw SQL, no shell execution with user input; output encode; configure restrictive CSP and security headers on web, sanitize rich text, safe URLs, strict origin allowlist. Limit rate/auth retries, OTP/SMS budget and expensive operations by authenticated account/tenant/IP with privacy safeguards. Use shared rate limiting in multi-instance production.
- File uploads: allowlist MIME/type and verify content/signatures/size server-side, randomized storage keys and tenant prefix, quarantine + malware scan before serving sensitive uploads, private URLs short TTL, recheck permissions and content disposition. Remove metadata from public photos if needed. CSV import preview/validation, formula-injection protection for exports (including spreadsheet-visible fields), progress limits, validated row mapping, no arbitrary code. No unnecessary government-ID or biometric collection.
- Payment integrity as section 7.5; enforce server-side amounts/entitlements, signature verification, replay/idempotency, ledger audit, least privilege/refund approvals. No sensitive payment data in logs/storage.
- Audit major changes: actor, tenant/branch, action, entity, time, reason, redacted before/after where appropriate and request ID. Immutable/append-only storage/access restrictions; no secret/PII dumps. Observability redact access tokens, contact data, QR and payment payloads; restrict access and retention.
- Privacy: collect only needed contact/member details, consent/notice for messaging, export/correction/deletion workflows, retention schedule for invoices/audit/legal obligations, secure backups and deletion, data processor inventory, region and cross-border review. Obtain appropriate India-specific legal review, terms/privacy/cancellation, tax and payments compliance, minors/guardian policy if applicable, accessible disclosure and app-store privacy labels. Do not assert legal compliance until reviewed. No unnecessary continuous location, biometrics or student surveillance.
- AI later: minimal authorized context, data not sent without appropriate policy/contract, prompt injection defenses, allowlisted deterministic functions, scoped tool access, no unconstrained SQL/credentials, explicit confirmation for payments/seat allocation/admin changes, rate limits and explainable outputs.

### Mandatory security tests

1. Tenant A owner cannot access tenant B student, seat, payment, export, upload, realtime room, report, invitation or related ID even with guessed identifiers.
2. Staff lacks owner, platform, cross-branch and refund/discount privilege unless explicitly granted. Revoked user/session cannot act.
3. Student sees only their own profile/membership/payment/tickets/focus; role switches cannot reveal previous tenant cache.
4. Web CSRF, XSS, injection, auth/session expiration, token replay, QR replay, uploads, CSV injection, rate limits, invalid webhook signature, duplicated events and concurrency are tested.
5. Secrets and PII absent from logs, repository, client builds and API errors. Production does not accept test credentials or callbacks.
6. Restore backup into isolated environment and verify data integrity; security issue triage before pilot.

---

## 11. Performance, availability and scaling

These are measurable engineering goals, not guaranteed performance. Start with a simple architecture; collect baseline and tune bottlenecks before adding infrastructure.

| Metric | Target under defined pilot workload |
|---|---|
| Public website Web Vitals (75th percentile) | LCP <=2.5 s, INP <=200 ms, CLS <=0.1 |
| Flutter first usable authenticated screen | <=3 s on representative mid-tier Android/4G after sign-in; measure cold and warm separately |
| Common filtered list/dashboard API | p95 <=300 ms server-side, excluding provider round-trips; document dataset/region |
| Transactional booking/payment initiation | p95 <=800 ms server-side under pilot load, excluding payment provider; correctness first |
| UI responsiveness | Smooth typical interactions and scrolling; profile release builds on modest devices |
| Availability / data | Pilot operational target 99.5% monthly; managed backups, recovery objectives initially RPO <=24 h/RTO <=4 h, tested and improved as budget allows |
| Reliability | Idempotent critical actions; no overlapping reservations or duplicate ledger entries under race/retry |

### Optimization tactics

- Flutter: use lazy list builders/virtualized tables, targeted rebuilds/selectors, immutable state, cache read-only data scoped by tenant and clear on logout. Debounce search and cancel stale requests, prefetch next small page, compress/responsive images, isolate expensive parsing/computation only when profile demonstrates need; no needless listeners/rebuilds. Lazy route loads where viable; limit package/bundle bloat. Use skeletons and paginated lists instead of downloading entire organizations. Profile release mode, not debug mode. Web marketing static where appropriate; lazy image loads, limited JS, CDN compression and cache, no heavy app bundle on landing page.
- Backend: SQL projections and bounded pagination, indexed query patterns, analyze query plans, avoid N+1, transactions short, connection pooling, batch import in chunks, streaming/async exports, background reports/receipt/notification tasks. Rate limit heavy operations; cache only measured read-heavy derived data with tenant/branch keys + TTL invalidation after commit; never use cache for reservation or payment correctness. Use lightweight aggregates/materialized reporting where justified and clearly state freshness. Avoid endless polling; invalidate/refetch and fallback refresh policy.
- Load-test realistic pilot dataset (e.g., 50 organizations × 2 branches × 200 members, representative seats/shifts, 12-month history; synthetic data) for list/dashboard, check-in spikes, concurrent holds, webhooks, export jobs. Start with 50 simultaneous users/100 burst operations; then 500 users and report throughput/latency/error rates/DB connection/CPU; only increase as measured. Separate concurrency from request rate; no claim of supporting 10,000 users before measured tests. Race tests must cover duplicate requests and two booking clients.
- Handle outages: bounded client/API timeouts, exponential retry for safe idempotent requests only, circuit breakers for unreliable integrations where justified, useful user errors and health checks. Webhook retries and reconciliation protect eventual consistency. If realtime fails display last update/refresh plus throttled polling; no false live status. Keep offline cache minimal and encrypted if sensitive; no irreversible financial or allocation finalization offline.

---

## 12. Testing, quality, deployment and operational readiness

### Test strategy

- Dart unit tests for business presentation logic, state controllers and format/date rules; widget tests for adaptive screens, forms, loading/empty/error/offline and role nav; integration tests on Android and Flutter Web, iOS simulator/device when available. Golden/screenshots for high-risk layout at phone/tablet/desktop; inspect actual visual results for overflow, contrast, keyboard and readability.
- Backend unit tests for domain state transitions and entitlement checks; integration tests against real PostgreSQL (not only mocked DB) for constraints, transactions, tenant isolation, race, imports, receipts and financial reconciliation; contract tests for OpenAPI/generated Dart client; E2E for owner/ staff/student / platform journeys; sandbox provider webhook tests.
- Marketing site: route/SEO/checkout validation, responsive preview, keyboard accessibility, pricing accuracy, pending/canceled states, no fake claims. Cross-platform: test Android native, iOS native (if toolchain), Flutter Web on Chromium plus Safari/Firefox where available, mobile Safari and Android browser, large desktop. Verify links/deep links, auth redirect, share/download/file picker and notification permission behavior.
- Data tests: local dates/overnight shifts, monthly end-of-month, leap year, time zone differences, non-overlap, changing plans midterm, canceled/expired holds/payment arrival, refunds, receipt idempotency, attendance duplicate/missed checkout, frozen membership + renewal, partial import rollback, tenant switch, plan downgrade feature restrictions, app reconnection.
- CI: format/lint, Dart analyze and tests, TS typecheck/lint/tests, migrations/DB integration, contract regeneration consistency, dependency & secrets scanning, build Android/Web/backend/site; signed release pipeline restricted. Do not mark iOS build verified unless actually ran it.
- All user-facing mock data explicitly demo; none of the seeded accounts, sample invoices or fake growth stats should masquerade as production. No passwords/secrets committed. Provide seed command, demo credentials only for local non-production with forced isolation.

### Deployment and observability

- Local compose (Postgres, API, worker, web; optional provider emulator/mocks). Flutter local app points to appropriate emulator/host through env config; no hard-coded production hostname, port or key. Document Android emulator/network config and iOS constraints. One setup command per environment where practical.
- Separate staging, production databases, merchant and OAuth keys, storage buckets and domains. Migrate backward-compatibly (expand, migrate, contract), backup before destructive changes, test rollback/forward recovery. Never run destructive migrations against real customer DB without approval and plan.
- Deploy API/worker independently using simple managed container hosting, DB managed service, CDN, HTTPS, health/readiness/liveness endpoints and autoscaling as observed. Public website SSR/static; authenticated Flutter Web on CDN with correct deep-link fallback and no stale sensitive content; mobile environment flavors dev/staging/prod with unique IDs and no secret keys. Domain ownership and TLS setup require confirmation; choose actual Lefyi domain after checks.
- Production telemetry: error rates, latency, API traffic, DB saturation/slow queries, job backlog/failure, webhook lag, payments mismatches, reservation conflicts, notification failure, crash-free sessions and business metrics. Structured logs with correlation IDs and retention/redaction. Define alert routing, support escalation, runbook, rollback procedure, backup restore drill, incident communication policy. Monitor cost (hosting, storage, SMS/WhatsApp, identity MAU, payment costs). Review privacy before analytics/crash reporting.
- Publish Play Store/App Store only after account ownership, signing keys, privacy disclosures, store review/payment policy and testing; create release checklist. Never imply live distribution merely because local build succeeds.

---

## 13. Implementation milestones and acceptance gates

Do not interpret this as a fixed schedule. Estimate after repository inspection and pilot feedback. Each phase should have small safe vertical releases; founder approves real external services. Use feature flags for later modules, not placeholder interfaces pretending functionality.

| Milestone | Deliverables | Exit gate |
|---|---|---|
| M0 – Foundation | Repo, ADRs, Flutter responsive shell/theme, routing, API contract, DB migrations, managed auth adapter, fake dev/test identity, tenant/branch scopes, CI, demo fixtures | Real auth path or explicit sandbox; isolation tests; app opens on mobile, common failure states; clean build |
| M1 – Mobile core | Owner/staff onboarding, branch, seats/shifts, student CRUD, membership plans, fixed/floating booking, attendance, basic dashboard | Concurrent booking/overnight tests; staff/owner/student role tests; complete owner admission + student membership view workflow |
| M2 – Collections and business basics | Hall invoices, manual recorded fees, receipt history, dues, sandbox payment adapter, webhook inbox/reconciliation, reports, backups/audit | Payment idempotency, verification and cross-tenant tests; ledger totals match; no insecure live payment |
| M3 – Commercial web | Responsive public site, pricing, owner sign-up/select plan/hosted sandbox checkout, SaaS billing/entitlements, admin tenant/plan tools, Flutter Web authenticated app; mobile sign-in uses same account | Public SEO and checkout, tenant/plan gating, tablet/laptop layout, canceled/pending payment and renewals tested |
| M4 – Growth and staff | Admissions CRM, trials, smart waitlist, freezes, voluntary release/day passes, seat layout editor/attributes, branch analytics, expenses/staff/lockers, import wizard, tickets | Owner can fill a future vacancy with valid consent/hold; import dry-run conflict tests; freeze/resale rules and cash close verified |
| M5 – Student experience and communications | Self-service renew/pay/QR/attendance/corrections/tickets/transfers/freeze, notifications/WhatsApp/email adapter, focus analytics, goals/streaks, referral, kiosk and offline read/provisional attendance | Native and web parity for critical flows, explicit opt-in/dedupe, accessible UX, invalid offline writes rejected |
| M6 – Intelligence | Rule-based revenue and renewal insights, branch BI, advanced reports, branded booking pages, optional AI read-only assistant behind flag | Metrics reconcile; estimates labelled; permission-filtered reporting; no unsafe AI write access |
| M7 – Marketplace | Verified publication, location/search/filter, availability+hold, bookings/reviews, moderation/disputes; cross-hall pass separate pilot | Supply in one locality, real inventory consistency, legal/payments review, support process, business adoption metrics |

### End-to-end acceptance scenarios (must demonstrate, not just UI screenshot)

- Owner registers, configures a branch, roles/seats/shifts/plans, admits student and sees seat occupancy/dues on Flutter mobile.
- Staff in authorized branch enrolls member and records manual payment; receipt visible to student; owner sees audit daily close. Staff cannot change plan/billing or refund outside permission.
- Student joins by QR/link, sees membership/seat/expiry, checks in/out, requests change and renews with verified payment (sandbox until provider approved).
- Two members try same overlapping seat simultaneously; exactly one succeeds, the other sees a conflict and alternative; future and overnight checks pass.
- Renewal/freeze/release creates correct future dates, no accidental double allocation; waitlist offer times out and goes to next eligible student; payment-after-expiration enters review.
- Website visitor compares plans, signs up, chooses/purchases plan, returns pending/confirmed correctly, signs in on mobile/tablet/web with same identity; cancellation/expiry behaves as configured.
- Owner with two branches can view authorized combined/filtered reporting, staff cannot see other branch, unrelated tenants cannot obtain any data or signed attachments.
- Student reports AC issue, staff resolves, owner sees service analytics; escalation and moderation tested as applicable.
- Error states: API offline, timeout, expired auth, invalid data, out-of-sync seat, provider rejection, duplicate webhook, background app, text enlargement, low-end Android, keyboard, 320px width, landscape tablet and desktop navigation.
- Developer workflow: from clean checkout, setup succeeds, migrations seed safe demo data, CI passes; reproducible build and documentation provided; untested environments explicitly listed.

---

## 14. Pilot and business validation

Interview owners, reception staff and students (15–20 owners and 25–30 student interviews are suggested targets), obtain consent, observe real workflows with anonymized examples, not just survey stated preference. Recruit 3–5 pilot study halls; compare current tools and pain points; test simple pricing and free-to-paid conversion; measure migration effort and owner activation. Focus on admissions lost to full capacity, vacant seat-days, payment verification/closing time, renewal recovery, complaints, time spent managing daily tasks, and student repeat usage. Define baseline before onboarding and compare after pilot; do not make causal or revenue claims without evidence.

Sales website emphasizes business gains and ease, not feature count or AI. Offer guided data import and quick setup, transparent pricing, exportability and real human support route. Marketplace launch only after meaningful local coverage. Target metrics: onboarding completion, time-to-first-admission, paid renewal rate, waitlist conversion, fee collection completion, issue resolution time, retention, support cost, occupancy reliability. Use aggregated minimum-necessary analytics, never student data for ad targeting without reviewed consent.

---

## 15. Pending founder decisions / safe defaults

- Brand spelling Lefyi chosen; final logo, trademark, domain and social handles not verified. No registration/purchase authorized.
- Flutter native first is explicit. Flutter Web for authenticated dashboard and Next.js public website; NestJS/Postgres backend is proposed and adjustable if existing repo requires another sound stack.
- Starter/Growth/Business prices are hypotheses; exact branch/staff/seat limits, billing intervals, free trial, tax/discount/refund terms, SaaS grace, and data retention must be approved before live sales.
- Merchant/provider onboarding and settlement for hall fees is separate from Lefyi subscription billing. Real credentials/identity accounts, phone/WhatsApp, payment callbacks, production hosting and app-store submissions require founder action or authorized configuration. Use test mode until then.
- Freeze/release, waitlist, overdue, cancellation, seat guarantees and privacy rules configurable per hall with safe defaults and explicit user consent; policies reviewed before marketplace and AI.
- Verify current legal requirements in India with qualified review, payment and store policies before commercial launch; no legal certification or security guarantee implied.

### Engineering references (consult current official documentation at implementation time)

- Flutter docs: https://docs.flutter.dev/ — adaptive UI, accessibility, performance, build and platform behavior.
- Dart docs: https://dart.dev/guides
- Riverpod: https://riverpod.dev/
- NestJS: https://docs.nestjs.com/
- PostgreSQL range types and exclusion constraints: https://www.postgresql.org/docs/current/rangetypes.html
- PostgreSQL row security: https://www.postgresql.org/docs/current/ddl-rowsecurity.html
- OWASP Application Security Verification Standard: https://asvs.owasp.org/
- OWASP cheat sheets: https://cheatsheetseries.owasp.org/
- Razorpay webhook validation/test: https://razorpay.com/docs/webhooks/validate-test/
- WCAG 2.2: https://www.w3.org/TR/WCAG22/
- Core Web Vitals: https://web.dev/articles/vitals
- Apple App Store review guidelines: https://developer.apple.com/app-store/review/guidelines/
- Google Play payments policy: https://support.google.com/googleplay/android-developer/topic/9857752

---

## 16. First message to Codex (copy together with this file)

Read this entire document as the implementation contract for Lefyi. Inspect the repository, produce a concise implementation plan and update the milestone checklist. Start with M0 and M1, mobile-first using Flutter/Dart; implement real working vertical slices with backend, database, security, adaptive UI and tests. Use the proposed stack unless an existing repository dictates a better compatible choice; explain deviations in an ADR. Prioritize simple, clean and maintainable code, premium and accessible UX, correct multi-tenant seat/membership/payment flows, measurable performance, and autonomous troubleshooting. Do not ask about routine dependency or build errors; resolve them safely and verify. Use sandbox/demo accounts and labelled adapters where credentials are not available. Do not activate live payments, publish or deploy production without permission. Continue milestone by milestone until the complete scoped product is implemented, recording actual verification and unresolved human-only dependencies. At each gate demonstrate real functionality, not just mock screens; never hide failures.

