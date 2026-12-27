# Lefyi implementation plan

The [brief](Lefyi-Codex-Implementation-Brief.md) governs all requirements including the full §6 backlog and §13 journeys. Each slice starts with data constraints, then authorization and API, Flutter integration, regression tests and a demonstrated flow. Keep gates open until verified.

- [x] M0 Foundation (local sandbox). Flutter mobile shell → sandbox session → scoped branch directory and persisted selection → clean setup, CI and mobile launch. Verify RLS, revocation, failure states, accessible adaptive layouts and builds.
- [ ] M1 Mobile core (active). Onboarding and invitations → branch schedules → physical seats and interval holds → student admission and versioned plans → fixed/floating membership → attendance and dashboard. Require real concurrent and overnight booking tests and owner/staff/student journeys.
- [ ] M2 Collections. Invoice snapshots → manual entries and receipts → verified sandbox inbox and reconciliation → reports. Reconcile ledger, retries, tenant tests and restore drill.
- [ ] M3 Commercial. Public Next.js site, separate SaaS checkout, entitlements, admin and authenticated Flutter Web. Verify SEO, session security, payment states, renewals and wide layouts.
- [ ] M4 Growth. CRM, trials, offers, freezes, releases, layout, operations, import and tickets. Verify consent, conflicts, expiry, branch analytics and cash close.
- [ ] M5 Student. Self-service, messages, focus, referral, kiosk and offline. Verify parity, accessibility, opt-in, replay and reconnect.
- [ ] M6 Insights. Reconciled BI, labelled scenarios, branded pages, optional permission-scoped read-only assistant.
- [ ] M7 Marketplace. Verify local supply, inventory, moderation, disputes, legal review and pilot metrics before launch.

## Evidence required

Track §11 targets with device, dataset and load. Cold/warm Android ≤3 s, lists p95 ≤300 ms, critical transactions p95 ≤800 ms. Run synthetic 50 × 2 × 200 data, 50 users then 500. No performance or availability claims before measurement.

Founder decisions remain open per §15 including provider accounts, branding, commercial terms, policy, region, domain, release and distribution. No production authorization.

## M0 evidence · 26 December 2026

- [x] Flutter 3.50.4, Riverpod, Dio, go_router, Material light/dark themes and debug-only role picker. Authenticated branch selection, refresh and sign-out. Directory is capped at 100 grants.
- [x] NestJS and Prisma build. PostgreSQL 18 migration and fixtures verified with five passing tests including pooled connection isolation, concurrent directory reads, a revoked grant write, cross-tenant and cross-branch denial, preference persistence and logout. npm audit reported zero findings after pinning patched transitive versions.
- [x] Flutter analysis clean. Eight tests passed including real Dart HTTP persistence, six widths (320 at 2× text) with offline/retry/empty/sign-out and primary action contrast. Initial HTTP run returned 503 during simultaneous SDK work. Repeat succeeded. Cause unconfirmed.
- [x] Local baseline via `node scripts/baseline.mjs` from apps/api against the running demo. Windows loopback, two grants, one warmup then 30 sequential HTTP reads including JSON parsing. Median 6.9 ms and p95 17.1 ms. This does not measure pilot load, server-only latency or mobile startup.
- [ ] Hosted CI, iOS simulator (requires macOS), authenticated web, managed provider sign-in, accessibility review with assistive technology, production readiness and §11 pilot measurements remain unverified. Sandbox only. No managed account has been connected.
- [x] Built debug APK and verified on API 36.1 emulator. System UI stalled on cold boot. After recovery the resumed smoke test passed owner branch selection, logout, restored selection, staff restriction and sign-out. Cold startup performance remains open.

## M1 evidence · 26 December 2026

- [x] Owner daily hours on existing branches, overnight display, validation, optimistic concurrency and database-triggered audit. Six backend and nine Flutter tests passed, including one successful write and one 409 from racing edits, staff/student denials, invalid times, tenant isolation, audit immutability for the app role, form validation and Dart-to-PostgreSQL persistence. Flutter analysis clean.
- [x] Owner seat creation and owner/staff interval availability with temporary holds. Seven backend tests and eleven Flutter tests passed. Two clients raced for one overnight interval. One won, one received 409. Verified adjacency, overlap, replay, expiry, branch/role denials, guarding active capacity during hours edits and Flutter alternative refresh. See [capacity decisions](docs/0002-capacity.md).
- [x] Rebuilt the Android debug APK. Verified [owner hours](docs/screenshots/owner.png) and [temporary seat hold](docs/screenshots/hold.png) on API 36.1. Corrected a 5½-hour expiry display offset. The regression compares UTC timestamps with the database. Confirmed the new hold at 21:35 showed 21:45 IST.
- [x] The first extended smoke run completed. On the expiry-fix rerun, Android's Pixel Launcher dialog intercepted the staff tap. The script failed at staff detail. Repeated the tap directly, verified [Central staff access](docs/screenshots/staff.png) and inspected the signed-out screen. Reliable unattended cold launch remains unverified.
- [ ] Branch creation, invitations, holidays, named shifts, capacity lifecycle beyond holds, admissions, memberships, attendance and dashboard remain open.

## M1 evidence · 27 December 2026

- [x] Student profiles on NestJS, PostgreSQL and Flutter. Creation, editing, search, pagination, archive and restore, linked self view, role and branch checks, audit, replay and stale-write handling. See [ADR 3](docs/0003-student-directory.md).
- [x] Nine backend tests and fourteen Flutter tests passed, analysis clean, Android debug APK rebuilt. The first concurrent run returned a 503. The separate HTTP tests and the full sequential rerun passed. Root cause remains unconfirmed. Device testing of these additional screens remains open.
- [x] Owner complimentary fixed-week admissions, seven-day availability and linked student history. Ten backend tests passed including competing admissions, late-conflict rollback, retry, overnight timestamps, archival guard and self-only reads. Seventeen Flutter tests passed including real admission and cross-session reads, confirmation and cancellation. Analysis clean and debug APK built.
- [ ] Pilot-only defaults are ₹0, one fixed seat and seven daily sessions. General plans, floating allocation, paid activation, renewal and device verification remain open.
- [x] Manual online attendance and read-only student history. Eleven backend tests and nineteen Flutter tests passed. Checked reservation eligibility, competing check-ins, request replay, late flags in the UI, checkout and student privacy. Actual check-in mutations exercised in the temporary database. The local Flutter HTTP test reads linked attendance. QR, corrections and kiosk remain open.
- [x] [Branch overview](docs/screenshots/overview.png) for owners and staff. One PostgreSQL snapshot counts current reservations, seats, active students, open visits and entries since local midnight. Verified branch isolation, student denial and checkout changes. See [pilot rules](docs/0004-pilot-memberships.md).
- [x] Eleven backend tests, nineteen Flutter tests and clean analysis. A separate Flutter UI smoke test passed twice against loopback NestJS and PostgreSQL. It checked staff directory access, student privacy, the linked membership, attendance history and sign-out. Added to CI. Hosted run pending.
- [x] Windows loopback demo, 30 sequential reads per endpoint after warm-up including JSON parsing. Directory p50 9.8 ms, p95 15.8 ms. Central dashboard p50 12.6 ms, p95 14.7 ms. Run `node apps/api/scripts/baseline.mjs` with the demo running. Pilot-scale performance remains unverified.
- [ ] Debug APK rebuilt and installed on API 36.1. Verified Lakeside owner metrics after Pixel Launcher stalled. System UI then stalled at sign-out and the display stayed black after relaunch. Closed the disposable emulator. Repeat the full Android role smoke test on a stable device. iOS remains untested.
- [x] Existing owners can add a branch in their organization with daily hours and 0–100 initial seats. Migration 007 creates the branch, owner grant, inventory and audit record atomically. The local pilot treats an active owner grant as authority to add branches in that organization. The endpoint stays disabled for managed identity pending commercial entitlements and organization-level permissions.
- [x] Twelve backend tests passed including concurrent duplicate creation, branch naming conflicts, cross-organization denial, revoked access and audit protection. Clean Flutter analysis, 21 tests and separate real HTTP role smoke passed. The Dart client created Test Annex, signed back in, read all four overnight seats and confirmed staff exclusion. A short-viewport widget test initially missed the off-screen control and passed after scrolling to it.
- [x] Android debug APK rebuilt with branch setup. The new form has Flutter widget coverage. On-device and iOS verification remain open.
- [x] Sandbox staff invitations with in-app delivery, recipient checks, single acceptance, decline, cancellation, expiry and revocation. Thirteen backend tests, 21 Flutter tests, clean analysis and real Flutter → NestJS → PostgreSQL owner and new hire workflow passed. A concurrent acceptance race yielded one success and one conflict. Revocation blocked the next request on the existing session.
- [x] Immutable named daily shift plans with 1–365 day durations, admission snapshots, date-aware availability and adjacent admissions. All 14 backend and 22 Flutter tests passed plus the role smoke and clean analysis. A three-night booking, invalid shift, overlap and adjacent start were verified on PostgreSQL. Current price remains ₹0.
- [x] Floating membership admission and single-session physical bookings with conflict refresh, private linked access and attendance seat snapshots. Fifteen backend tests passed including seat contention, membership isolation and different shifts overlapping across midnight. Clean analysis, 23 Flutter tests, real role smoke and Android APK build passed. The Flutter conflict test uses a simulated race. PostgreSQL tests exercise concurrent requests. On-device verification remains open.
- [ ] M1 remains open for account and organization onboarding, verified identity and delivery, holidays, other plan types, attendance corrections and the remaining owner dashboard workflows.
