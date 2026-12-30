# Lefyi

Local foundation for the [implementation brief](Lefyi-Codex-Implementation-Brief.md). See the [milestone gates](IMPLEMENTATION_STATUS.md), [identity boundary](docs/0001-foundation.md) and [OpenAPI contract](packages/contracts/openapi.yaml).

## Run the local Flutter web demo

Preview the [role chooser](docs/screenshots/role-selection.png), [branch dashboard](docs/screenshots/branch-home.png) and [responsive dark theme](docs/screenshots/dark-preview.jpg). Screenshots use synthetic demo records. The app follows the device theme. Use the navigation bar on phones or the sidebar on larger screens. **More** opens branch tools, and **Home** returns to the top of the dashboard.

Start the local demo API on port 3100 using the backend instructions below. Run these commands from the repository root with Flutter on PATH.

```powershell
Set-Location apps/mobile
flutter pub get
flutter build web --debug --no-web-resources-cdn --dart-define=LEFYI_DEMO=true --dart-define=LEFYI_API=http://127.0.0.1:3110/api/v1/
Set-Location ../..
node infra/web-demo.mjs
```

Open [the local workspace](http://127.0.0.1:3110/) and choose a demo role. The local server forwards API calls to the same database used by Android. Reloading the page clears the in-memory login. Use synthetic records and keep the server on loopback. Never publish a demo build.

In another terminal, run `node --test infra/web-smoke.mjs` from the repository root to check assets, origin restrictions, demo role tokens and private report access.

The app bundles Instrument Sans, Noto Sans and Noto Sans Devanagari under the SIL Open Font License. License texts live in [assets/fonts](apps/mobile/assets/fonts). The study hall illustration is drawn in Flutter and requires no network connection.

## Test private study sessions

1. Sign in as a student and open **Study focus**. While idle, use **Edit goal and exam** to choose a daily goal in minutes and an optional exam date. The default goal is 60 minutes.
2. Enter a subject, start a session and reopen the page. The timer continues across navigation and restarts. Use **Take a break**, then **Resume**. Only active study counts toward the goal.
3. Finish the session. Review the 28-day grid, daily totals and subject breakdown. Days use IST, including sessions spanning midnight. The streak applies the current goal across the displayed period and allows today to remain unfinished.
4. Focus records are private to the student within that branch. They never count as physical attendance. Timer changes require a connection. If a request fails, refresh to check whether it reached the server.

## Test a seat layout

1. As owner, open **Seats**, choose a valid future interval and open **Seat map**. The branch total includes unplaced seats. Room totals include only seats assigned to that floor and room.
2. Tap an unplaced seat. Enter a floor, room and position from row 1–30 and column 1–30. Choose AC, Window, Socket or Private cabin as appropriate. Save and reopen the map to confirm persistence.
3. Long press a marker and drop it onto an empty cell, then confirm. Alternatively, open **Room list**, tap the seat and edit its coordinates. Entering a different room or floor moves the marker. Reservations stay attached to the same physical seat.
4. Try assigning another seat to the same cell. A conflict refreshes the map without overwriting the first seat. Staff can inspect the layout and interval availability. Only owners can reposition seats.

## Test a voluntary day pass

1. Sign in as a linked student. In a fixed membership with at least two purchased sessions, open **Session releases** and choose a future date. Review the seat and replacement times in IST. Confirm **List session**. The original seat stays booked until sold.
2. Try **Withdraw** and relist. The offer closes at midnight IST when the service date begins, even for overnight shifts. An unsold session stays with the student.
3. As owner, open **Day passes** in the same branch. Choose a matching paid one-day plan or create one. Enter another active student's exact code. Check the name and amount before approving credit. The buyer gets an unpaid invoice. Record collection separately.
4. Refresh both membership histories. The buyer has the original session. The seller gets the same seat and shift on the day following the original term, without cash compensation. The duration purchased at renewal stays unchanged. Only one sale per term is supported.

Pending changes, active renewal requests, completed renewals, affected holidays or an unavailable replacement can block the sale. A failed sale leaves the original reservation intact.

## Test a freeze or transfer

Use synthetic data. Choose a future fixed-seat term from **My profile → My membership** as the linked student, or **Students → Memberships** as owner. Open **Freeze or transfer** on that term.

1. Request a freeze using the first and last service dates. Review the new last session date before sending. The default is one freeze per term, at most seven days, with at least one day's notice on plans of three days or longer. Owners can change the branch policy here. Setting the maximum to zero disables new freezes.
2. Sign in as owner and open **Freeze & transfer requests**. Review the reason and dates. Approval keeps the seat blocked during the freeze, prevents check-in for those sessions and appends the same number of sessions at the end. The fee and the duration purchased at renewal stay the same. An overnight session belongs to its start date.
3. Request a different seat label in the same branch. Approve between sessions. An open visit, an active session or a conflicting future reservation prevents the transfer. A failed approval keeps the previous allocation intact. Resolve the conflict and retry, or decline the request.
4. Return to membership history to check the seat, dates and request decisions. A requester can withdraw a pending request. Resolve outstanding renewal requests before changing the term. Holidays cannot overlap a freeze or its replacement sessions.

This workflow covers fixed seats. Floating bookings remain per session. A freeze does not authorize day-pass resale or move money.

## Test admissions and waitlist matching

1. Sign in as owner and open a branch with hours, seats and a shift plan. Open **Admissions & waitlist** and choose **New enquiry**. Use synthetic details. Contact permission is optional for walk-ins.
2. Pick a plan, future start and follow-up. The seat label and total budget are optional. Check **Due today or earlier**, schedule a visit and record a trial. Scheduling here records a follow-up date only.
3. Choose **Join waitlist** and set the next follow-up. Create a second enquiry for the same seat and dates. As owner, open **Waitlist** and choose **Hold next available seat**. By default the oldest eligible request gets a ten-minute offer covering every session. The matcher skips over-budget plans, holidays, outdated plan versions and occupied seats. Trial dates do not block seats.
4. Open **Offers** and refresh before accepting. **Return to queue** releases remaining holds and moves the request to the back. After expiry, run matching again for the next eligible person. A request can receive up to three offers. No automatic messages are sent.
5. To accept on behalf of the visitor, choose **Confirm admission** and enter a fresh student code. Check **Admitted → Membership & invoice**. A paid plan creates an outstanding balance. Confirming the admission never records a payment. Duplicate codes or an existing profile with the same phone require manual review.
6. Open **Waitlist settings** as owner. Switch to earliest start, enter a reason and pause matching. Staff can still add requests. Existing holds keep their expiry times. Resume matching to prioritize the earliest eligible start, with older requests first for ties.

The dashboard links to new enquiries, due follow-ups and waiting requests when each count is positive. An enquiry may also be due for a follow-up, so these counts overlap.

## Test a student import

Sign in as owner and open **Students → Import students** using the upload icon. Choose [sample-students.csv](docs/sample-students.csv), preview both rows, check for conflicts and confirm. Search for `SAMPLE-001` after reopening the branch. Choose the same file again to check that the preview reports duplicate codes without changing the roster.

Use UTF-8 CSV files of up to 48 KiB with one header row and 1–100 students. Use one line per student. In **Match CSV columns**, check the suggested matches for `code`, `name` and optional `phone` or choose custom columns such as Roll and Full Name. Use 2–100 distinct, non-empty headers. Only selected fields are sent to the API. Quote names containing commas. Leave phone blank or use the +91 country code and ten mobile digits. This creates profiles only. It does not create memberships or send invitations. Use synthetic records for testing.

## Test a locker allocation

1. In the Central demo branch, open **Lockers** as owner. Add a label, rent per allocation and refundable deposit in rupees.
2. Sign in as the linked student at Central. Choose an inclusive date range under **Availability**, request the locker and check **My requests**.
3. As staff or owner, approve the request. Check that overlapping dates are unavailable. Pending requests do not reserve inventory.
4. As owner, record the simulated offline collection of rent plus deposit. Release the locker after handover, then record the full deposit refund. The student can verify both entries in the request history.

Locker accounting is separate from the membership cash drawer. These actions record amounts only. They do not move funds. Use synthetic data.

## Local development

Use Node 22.20.0, npm 10, PostgreSQL 18 binaries, Flutter 3.50.4 with Dart 3.14.4, Java 17 and the Android SDK. On Windows the default PostgreSQL bin directory is C:/Program Files/PostgreSQL/18/bin. For other paths set PG_BIN to the absolute bin directory. On Unix place initdb and pg_ctl on PATH and use an unprivileged account.

Run these PowerShell commands from the repository root in terminal one.

```powershell
Set-Location apps/api
npm.cmd ci
npm.cmd run build
npm.cmd test
$env:NODE_ENV='development'
node dist/main.js
```

The server binds to loopback on 3100. It initializes a private PostgreSQL cluster on 55438 under ~/.lefyi-demo, applies 001_workspace.sql and seeds fixtures on first start. Test runs use a fresh temporary cluster on 55437. No existing PostgreSQL service or database is required. Keep the local key and cluster private. Use Ctrl+C to stop. If interrupted, use pg_ctl status and pg_ctl stop with -D pointing specifically to ~/.lefyi-demo/db before restarting. Keep demo data synthetic. Any local client can choose a demo role.

In a second terminal with an Android emulator running, from the repository root:

```powershell
Set-Location apps/mobile
if (Test-Path "$env:TEMP\lefyi-sdk\flutter\bin\flutter.bat") {
  $env:Path = "$env:TEMP\lefyi-sdk\flutter\bin;$env:Path"
}
flutter pub get --enforce-lockfile
flutter analyze
flutter test --dart-define=LEFYI_API=http://127.0.0.1:3100/api/v1/
flutter test --dart-define=LEFYI_API=http://127.0.0.1:3100/api/v1/ smoke/roles_test.dart
flutter run -d emulator-5580 --dart-define=LEFYI_DEMO=true --dart-define=LEFYI_API=http://10.0.2.2:3100/api/v1/
```

Use the device ID from flutter devices. For an iOS simulator use macOS, Xcode and the loopback API URL. The demo is debug-only. Managed login, physical devices over a network and authenticated browser sessions are not enabled. No live credentials are needed.

Run the role smoke test after the main test suite. It uses real HTTP with the synthetic profiles and pilot membership created by the suite. For Android UI automation, run `./infra/android-smoke.ps1 -Device emulator-5580 -WithMembership` from the repository root after installing the debug build. Substitute your emulator ID.

### Start an empty hall

Choose **New owner** → **Set up your hall**. Enter a fictional organization and first branch name. Saving creates an isolated workspace in Asia/Kolkata without a payment card. Set daily hours and then open Seats to add inventory. These steps persist independently. Staff invitations are optional. Use Students to register a profile and open Memberships to set up shifts and admissions.

This is one shared demo identity per local database. The first hall persists across sign-ins. The original Owner account still opens the preconfigured demo. Migration 013 restricts first-time registration to the New owner identity. Managed contact verification and production registration remain outstanding.

### Check access

Choose Owner and switch between Central and Lakeside. Sign out and sign back in to check the saved branch. Staff can use only Central at Banyan. Student can switch organizations between Banyan and Lotus. Refresh rechecks grants. Selections are preferences and never authorize access. Sessions are held in memory and expire after 15 minutes. Demo accounts share preferences by role.

Owners can select **Set daily hours** and enter times such as 19:30 and 06:00. Closing earlier than opening means the following day in the displayed branch time zone. Equal values are rejected. Saving updates the version and writes an audit event in the same transaction. Other users see the saved hours after refreshing. A stale edit requires refreshing before saving again. The local HTTP test sets Lakeside to the example hours and selects it for Owner.

The local runner applies migrations 002 through 014 to new and existing demos on startup. Install PostgreSQL with btree_gist available. The hours update trigger records changes in hours_audit. The application role cannot read, update or delete these audit rows. Active or future holds, blocks, reservations and unexpired floating memberships prevent hours changes.

### Manage seat maintenance and holds

Open **Seats** and choose a future interval within branch hours. Owners can select **Block for maintenance** on a free seat. The database rejects overlaps with bookings, other blocks and live holds. Choose **Remove block** to release the entire interval shown in the confirmation. Team members can release their own holds. Owners can release any hold in their branch. This never cancels a confirmed reservation.

Availability shows the earliest conflict in the selected window. Narrow the time range to inspect a later conflict. Browse inventory in pages of 100 seats.

### Schedule a holiday

Open Branch holidays to see full-day closures in the selected branch. Owners can add or reopen future dates. A closure starts at local midnight and ends at the next midnight. A session ending exactly when the holiday starts remains valid. A session continuing into the holiday conflicts. The server rejects closures affecting reservations, active holds or floating access and rejects new bookings that would overlap a closure.

### Add a branch

Open an existing branch as Owner and select **Add branch** below Seats. Confirm the organization name, enter a distinct branch name and daily opening and closing times in IST, then choose 0–100 seats. Zero leaves inventory empty for custom labels. Other counts generate labels starting at A-001. Select **Create branch** to open the new workspace. If a connection drops, retry without editing to reuse the request key. If you already left the form, refresh the branch directory before trying again.

Only the creating owner gets access. The local HTTP suite leaves a synthetic Test Annex with four seats and overnight hours in the demo database. The setup endpoint is enabled for local demo identity only. Account creation, initial organization registration and commercial branch limits are separate work.

### Invite staff in the sandbox

As Owner, open Staff invitations in a branch and invite New hire. Sign out and choose New hire → My invitations. Accept to enter that branch or decline to close the invitation. Sign back in as Owner to cancel a pending invitation or revoke active access. Refresh the workspace to check current grants. Access changes apply on the next server request.

Migration 008 uses a separate demo subject, always grants the staff role and records each change. Invitations expire in 24 hours. There is no external delivery or verified contact in this demo. The existing Staff fixture remains separate. Reserve Test Annex for the automated role test.

### Check branch totals

The owner and reception home screen displays a timestamped branch snapshot. Reserved now counts confirmed seats for the current instant over configured physical seats. It excludes temporary holds. Checked in counts visits without a checkout, including missed checkouts. Active students counts distinct students between the first opening and final closing of their membership. Entries today counts check-ins since branch-local midnight, including repeat visits. Refresh totals after work on another device. The app refreshes when you return from Students or Seats. Owners also see cash recorded since local midnight and outstanding fees across all branch admissions, including scheduled memberships.

The owner breakdown separates gross cash received, cash returned, net cash, manually matched UPI and simulated online credits. Each entry counts on its posting day in branch time, including refunds for earlier payments. Pending transfers and payments held for review do not count. These are collection figures, not recognized revenue.

### Compare branches

As Owner, select **Compare branches** on the dashboard. The server returns only branches in the current organization where you have active owner access. Select the branches to combine or choose **Include all**. Net collections include cash and matched UPI after returns. Simulated payments are excluded. Each branch uses its local day. Reserved now is a current count against configured seats, separate from physical attendance. Active students appear per branch so a shared member is never presented as two unique students across the organization.

### Find unpaid invoices

As Owner, open **View outstanding invoices** below the branch balance. The list includes unpaid and partially paid invoices, including future memberships. It shows up to 25 entries per page in order of first service date. The count and total cover all pages. Select an entry to review its current balance, receipts and payment history. Returning refreshes the list from the first page. A refund can put a previously settled invoice back on the list. An outstanding balance alone does not establish that payment is overdue.

### Try in-app payment reminders

As the demo Student, select the branch and open **Payment reminders**. Turn on **Allow payment reminders**. The setting starts off and applies to this branch only. Use a priced membership linked to the same student with an outstanding balance.

As Owner, choose **View outstanding invoices → Remind in app**. Check the student and amount before posting. The API rejects changed balances and invoices with payments awaiting confirmation. Delivery requires an active linked student and opt-in. Only one reminder per student per branch-local day is allowed. No email, push or WhatsApp message is sent.

Reopen **Payment reminders** as Student. Select an entry to mark it read and see the invoice. The inbox shows up to 25 recent reminders, one per open invoice, with current balances. A pending UPI transfer or checkout hides the reminder during review. If rejected, the unpaid reminder reappears. Settling an invoice clears its reminder. Turning reminders off hides old items and stops delivery. Turning them on again starts a new inbox period.

### Review staff collections

As Owner, open **Collections by date and staff** on the branch dashboard. The report opens on the last seven days including today. Pick up to 92 consecutive dates. Expand a collector to see cash received, cash returned, matched UPI and entry count. A refund appears against the person who recorded it. Matched UPI appears against the original reporter on the date of approval.

Net collections equal cash received plus matched UPI minus cash and UPI refunds. The online simulator shows credits less simulated refunds separately. A day can have negative net collections when earlier payments are returned. Pending transfers, drawer expenses and withdrawals do not change this figure. Use **Save daily CSV** to refresh permissions and save one row per posting day and collector in INR. The CSV omits login identifiers, student details and transfer references. Treat it as private financial data.

### Report and resolve a service issue

As a linked Student in Central, open **Service tickets → Report a problem**. Choose a category and describe the location and problem without personal information. Use synthetic details in the demo. Students see only their own reports.

As Staff, Manager or Owner in the same branch, open **Service tickets**. The active queue shows the oldest reports first, 25 at a time. **Claim ticket** assigns it to you. Use **Release ticket** to return it to the queue. Owners and managers can release another team member's assignment. Only the assignee can choose **Mark resolved** and write a resolution.

Return as the reporting student and refresh. Choose **Confirm fix** to move the report to Closed, or **Reopen ticket** to request another review. If two people act on the same version, refresh to see the winning change.

### Triage maintenance and attach a photo

The Maintenance filter automatically includes open and assigned AC, Wi-Fi, charging, water, washroom and furniture reports. Resolution removes the report from this queue. Reopening restores it. This filter never changes seat availability. After claiming a ticket, choose **Start work** and select priority. The pilot uses a 24-hour resolution target for standard reports and 4 hours for urgent ones, measured from submission. **Overdue** shows unresolved reports past that target.

As a student, select **Add photo** on an open report. Choose one JPEG or PNG of at most 2 MiB and 16 million pixels. Use synthetic images in the demo. The API quarantines uploads for Windows Defender or ClamAV scanning, then re-encodes to JPEG with a maximum edge of 1280 pixels. The Linux host needs clamscan with current definitions. Failed scans block storage. The authenticated photo endpoint checks access on every read. Photos are stored in the private PostgreSQL demo database and included in backups.

### Compare operating costs

Open **Collections by date and staff** as Owner and choose a period of up to 92 days. The cost section groups cash expenses by category and compares the total with the immediately preceding period of the same length. Withdrawals reduce drawer cash but are excluded from expenses. The cash surplus estimate subtracts recorded expenses from net collections. Missing expenses and days without a completed register can make the estimate incomplete. **Save expense CSV** exports totals in INR per day and category with separate expense and withdrawal columns.

### Check student profiles

Use only fictional data. In Central, choose Staff → Students → Add student. Enter a branch-specific code and a name. The optional Indian mobile number is unverified and does not link a login. Reopen the row to edit or archive it. Select Archived to restore a profile. The search field accepts names or codes and returns 25 students at a time. Submit with the search icon or keyboard. Students with upcoming or active sessions cannot be archived.

Sign in as Owner and select Central to see the persisted changes. In Lakeside the records are separate. Student → Central → My profile shows only DEMO-001. The same account at Lotus sees an unlinked state. The local HTTP test also creates TEST-RECEPTION in Central. Profile creation does not grant a seat, collect fees or activate membership.

### Set up daily shift plans

In a configured branch, open Students → Memberships on a student as Owner. New shift plan saves a name, a daily window within branch hours, a total fee and a duration of 1–365 consecutive days. Choose plan switches between saved plans and the default pilot week. An overnight shift uses the date on which its session starts. The last session must start within the next 365 days.

The sandbox accepts ₹0 through ₹999999.99 per plan. The total is stored in integer paise. Confirming a positive-fee admission generates a unique demo invoice reference and a single line in membership history. The plan and amount are fixed at admission. The hall fee is separate from Lefyi subscription billing. No tax or discount is applied.

### Renew a membership

As Owner, open **Students → Memberships** and select **Renew same plan** on the latest eligible term. Review the student, dates, seat or floating access and price. The previous invoice must be settled. The app schedules the next block of sessions starting on the first service date after the original term, including for overnight shifts. The first session must start on a future service date. Use a new admission for a different seat, changed plan or a gap.

On the owner dashboard, **Upcoming renewals** lists the last service dates in the next 7, 30 or 180 days, starting today in branch time. For overnight shifts this is the date the last shift starts. Scheduled terms are included. Archived students and terms with another membership already scheduled after them are excluded. Select a student to open membership history. Returning refreshes the list. Being listed does not guarantee seat availability or eligibility.

For a priced renewal, **Approve credit and renew** explicitly grants access on credit and creates a separate unpaid invoice. No funds move. The new term requires the same valid plan, price and hours. Fixed seats must be available for every session. Floating renewals keep floating access and require separate bookings. A failed seat allocation rolls back the entire renewal. On a timeout, refresh history before retrying. Students can request renewal for a settled final term ending within 180 days by choosing **Request renewal** in membership history. This sends the request to the owner without reserving a seat or charging a fee.

As Owner, open **Upcoming renewals → Pending requests** and select the student. Choose **Review student request** to approve through the normal renewal flow, or **Decline request**. Students can withdraw before approval. Withdrawal and rejection close the request for that term.

### Renew after sandbox payment

For a priced request in the demo, choose **Offer test checkout** to let the student pay before access is granted. No money moves. This offer does not hold the seat. The owner cannot also grant credit while the payment is pending or held.

As the linked Student, refresh membership history, select **Open renewal payment** on the original term and simulate approval. For a delayed confirmation use **Check payment status** or wait for reconciliation. Return to membership history for the new term and open its invoice for the receipt. A declined checkout leaves the request open for a new offer.

The server verifies the simulated capture, checks the request, plan, account access, original balance, closures and availability again, and commits the renewal, all fixed sessions and the paid invoice together. If access cannot be granted, the original term shows a held payment. As Owner, open that payment and choose **Return held test payment**. No credit is posted for a held payment.

### Record a sandbox cash payment

As Owner or Staff, select **Students → Memberships → Balance and receipts** on a priced membership. Enter the cash received, select **Record cash** and review the student, amount and remaining balance before confirming. Each confirmed entry creates one permanent demo receipt. A linked student can view the same receipt under **My profile → My membership**. Use synthetic data only. The demo cannot process real money or issue tax documents.

After a timeout, use **Retry same entry** to reuse the original key. If you leave the screen, refresh and check the receipt history before entering anything else. A concurrent payment changes the balance and invalidates other submissions based on the old amount. The API rejects overpayment and permits partial payments. Cash totals exclude Lefyi subscription revenue.

Select **Save PDF** or **Save text** below a payment. Choose a private destination. The copy includes the branch, plan, invoice and receipt numbers, amount, timestamp and balance immediately after that payment. Contact details and transfer references are omitted. Saved files remain on the device after sign-out. The embedded PDF fonts cover Latin and Devanagari. Use the UTF-8 text copy for other scripts.

The payment transaction saves a receipt snapshot. Migration 027 backfills older payments using the historical ledger amount, time and balance, the membership plan and the hall and branch names at migration time. Refunds do not rewrite issued receipts. A separate worker renders each stored PDF outside the checkout transaction. If it is still preparing, wait briefly or use the text download. Rendering retries up to five times. A failed or interrupted render never requires entering the payment again.

### Review a manual UPI transfer

Use synthetic data only. As Staff, open a priced membership with an outstanding amount and choose **Balance and receipts → Report UPI transfer**. Enter a positive amount and a fictional 12-digit reference. The length is a sandbox convention. Never enter a PIN or account credentials. Pending reports leave the balance unchanged.

As Owner, open the same invoice. Review the amount and reference against the hall's own records before choosing **Match credit** or **Reject**. The demo has no bank connection. Matching issues a manual receipt and reduces dues once. A rejected report stays in history and releases its reference for correction. If another payment reduces the balance below the reported amount, the server blocks matching. Resolve the discrepancy separately.

Students can see matched receipts without internal transfer references. The daily drawer and owner cash totals include cash only. Use the latest client for manual transfers because older builds label all receipts as cash.

### Test online checkout locally

Use a demo build with a synthetic invoice. Open **Balance and receipts** as the owner or linked student and select **Start test checkout**. The API fixes the amount from the current balance. Only the person who started the order can simulate approval, decline or a delayed confirmation. No money moves and no payment credentials are needed.

After **Delay confirmation**, the balance stays due until **Check payment status** or a background check processes the stored outcome. The local API checks up to 20 outcomes every minute once they are two minutes old. Refresh the invoice to see the receipt. A second delivery cannot create a second credit.

If a cash entry changed the balance first, the order stays under review and blocks new online orders. As owner, select **Return held test payment** and check the amount before confirming. This records a simulated return of the full uncredited amount, preserves the existing cash receipt and allows a fresh checkout for any outstanding balance. Students can see the review state but cannot resolve it.

Simulated receipts stay out of cash totals and cannot be refunded as cash. The local simulator signs events with a temporary process key. It does not connect to a payment gateway.

### Record a cash refund

As Owner, choose **Record cash refund** below the original cash receipt. Enter the amount already returned in the demo and select the reason. Review the student, receipt and amount before confirming. The app records a permanent reversal, leaves the original receipt intact and increases the outstanding balance. Membership dates and seat reservations stay unchanged. The owner dashboard shows cash received minus refunds since branch-local midnight. Refunds count on the day of return, even for an older payment.

If the connection fails, retry the same entry or refresh the invoice and check the refund history. Do not return the payment twice.

### Record UPI and simulated refunds

As Owner, select **Record UPI refund** below a matched transfer. Use a unique fictional 12-digit reference for a refund already made outside the demo. Check the reference and amount before confirming. The app never sends a UPI payment. The reference stays out of the invoice, receipts and reports.

For an already credited simulated receipt, choose **Simulate online refund**. This records a test reversal only. Both options allow partial or full refunds up to the remaining refundable amount. The outstanding balance increases, the original receipt stays unchanged and the cash drawer is unaffected. Only uncredited payments held for review use **Return held test payment**.

### Close a day

As Owner, choose **Daily cash close** on the branch home screen. Select a completed IST day. Record cash expenses for supplies, maintenance, utilities, rent, salaries, internet or other costs, and any withdrawals, before staff count the drawer. These entries are permanent. Check the list after a connection failure before entering another amount.

As Staff, choose the same day and submit the opening float and counted cash. Expected cash equals the opening float plus cash receipts minus refunds, expenses and withdrawals. A changed outgoing total requires refreshing the register before submitting. Each branch has one count per day. As Owner, open the same date to accept the count or flag it for investigation. The decision is final in this demo. A branch needs a separate staff member to submit the count.

Plans are immutable and scoped to a branch schedule version. Changing the opening hours retires earlier versions from new admissions. Existing memberships retain their plan name, hours and dates. For an adjacent renewal, choose the first date after the previous plan's final session start. A separate admission confirmation is required.

### Check fixed-seat admissions

For a fresh sandbox, set Central hours and add at least one seat before admitting a student. The HTTP integration tests configure Central if unset and use PILOT-01 for a complimentary membership for DEMO-001. They leave the membership in the local database. Existing future sessions prevent changes to branch hours.

As Owner, open Students → Memberships on a student row. Choose a future date, choose an available seat and review the seven daily sessions. Cancel leaves inventory unchanged. Confirm commits all seven sessions together. To inspect a linked membership, sign in as Student and open Central → My profile → My membership. Reception can read the branch history but cannot grant a free week.

The free week is a local demo assumption. The fixed version costs ₹0, uses branch daily hours and starts between tomorrow and 358 days from today in Asia/Kolkata. End-exclusive is the first day without a new session. For overnight hours the last session ends on that day. A temporary hold blocks admission until it expires. This slice does not convert holds, invoice or process payments. History shows the latest 25 memberships.

### Check floating access

As Owner, select a student, plan and start date, then choose **Grant floating access**. Confirming the membership leaves seats available until someone books a session. Open **Session bookings** in membership history as the linked student or as branch staff. Choose a session start date and seat, then confirm. A conflict refreshes alternatives. Returning to that date shows the actual booking. Only one reserved seat per membership and session is allowed. The demo grants no capacity guarantee.

The HTTP test creates TEST-FLOAT in Test Annex and persists an overnight booking. PostgreSQL tests separately exercise linked student access and competing reservations. Check-in requires a confirmed reservation and stores the seat used on that visit.

### Check attendance

Open Students → Attendance on a profile. Reception, managers and owners can start a visit during the student's actual reserved interval. Only the open visit can be checked out. Unclosed or late visits beyond scheduled end are flagged for review. Students can view their own latest 30 visits under My profile. This slice is manual and online only. A scheduled future admission does not authorize early entry. The backend tests use an isolated, currently active reservation for concurrency checks.

### Check in with a QR code

During an eligible reservation, open Student → My profile → Attendance → Show check-in QR. A code lasts at most 60 seconds. A new code replaces the previous one. As staff, open that student's attendance page in the same branch and choose Scan QR. The scanner requires camera access. Use the manual check-in control if camera access is unavailable.

The QR payload contains a random single-use value. PostgreSQL stores its digest and binds it to the student, branch and current reservation. The server consumes it in the same transaction as the visit. A scan cannot log into the account. Keep the demonstration local and use synthetic identities only.

### Review an earlier departure

If a checkout was missed, first confirm the student has left and use **Check out**. This records the current time and removes the visit from the open count. For visits closed after the scheduled end, staff and managers can select **Correct late checkout**, choose a reason and enter the actual departure. The owner sees the reason before deciding. A staff proposal and a student request share the same single review per visit.

On a closed visit, the linked student can select **Report earlier departure**. Choose a date and time in IST between check-in and recorded checkout. The branch owner can approve or reject the request on the same student's attendance screen. Refresh to see the decision. The original checkout and proposed time remain visible. Approved departures determine late flags. One request and one decision are allowed per visit. This does not change check-in or close an open visit.

### Exercise database recovery

Run `npm run build` then `npm test` from `apps/api` with matching PostgreSQL server and client tools. The final test creates a custom-format dump of synthetic records on port 55437. It restores into an empty database in the same disposable cluster using the existing roles. It compares branch access, branches, students, memberships, reservations, attendance, corrections and staff events and checks restricted reads and audit permissions. Test teardown removes the archive with the temporary cluster. The persistent demo on 55438 is untouched.

Before a production pilot, configure encrypted backups and separate recovery credentials. Restore into an isolated environment with external delivery disabled, provision roles independently, verify grants and data against a known snapshot, and record the recovery point and elapsed time. Stop on any mismatch. The local drill does not verify off-site storage, role recovery or production recovery objectives.

### Check seats

Set hours on Central as Owner. Open **Seats**, add A-01 and A-02, then choose a future date and interval. Staff can check availability and place temporary holds in Central. Student access to this staff inventory is denied. The API accepts intervals within one daily opening window up to 366 days ahead. The local slice only supports Asia/Kolkata. The date picker uses the start date. An earlier end time means the following day. Availability shows at most 100 seats by label. Refresh to check again.

Holds last ten minutes and expire by server time. The local HTTP test creates DEMO-01 at Lakeside and holds a future overnight interval when available. After the test, use the Windows Android smoke script with -WithSeats against a fresh demo to hold tomorrow's interval. Wait for expiry before repeating. No payment, admission or confirmed booking is created.

### Data flow

Organization → branch → branch_access (principal, organization, branch, role). Preference references the complete grant key. PostgreSQL policies read a transaction-local principal under lefyi_app. The API checks grants again when selecting a branch. Directory responses are capped at 100 grants. Add cursor pagination before onboarding larger accounts. SQL migrations own the schema. The Prisma model maps preference writes. Never apply db push to this partial model.
