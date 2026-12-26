# ADR 2 · Seat capacity and operating hours

A branch publishes one daily interval for the first local slice. A smaller closing time denotes next-day closure. Equal times remain ambiguous and are rejected. The server accepts local dates and minute-precision times only for Asia/Kolkata until other time zones and DST ambiguity policies have tests.

Use PostgreSQL UTC instants and half-open ranges. A GiST exclusion constraint rejects overlapping live entries for the same physical seat across holds, future reservations and blocks. The physical seat key is globally unique and its composite foreign key binds organization and branch. A hold is not a membership. No guaranteed floating capacity, payment or consent is implied.

The API and RLS both restrict access. An owner can create seats. Owners, managers and reception staff can check intervals and place temporary holds. A transaction-local shared advisory lock allows concurrent attempts and excludes schedule edits. Updating hours uses the corresponding exclusive lock and rejects changes when future inventory is occupied. The exclusion constraint remains authoritative even if two clients both read available.

The request key is unique per branch and actor. A matching replay returns the original ID and expiry, while reuse for another interval is a conflict. Server time determines expiry even without a cleanup job. Reads exclude stale holds and a write retires any stale hold on the seat inside the same transaction. Availability is a snapshot. On a conflict Flutter refreshes the alternatives. Before production add scoped cancellation, hold confirmation, durable audit history for all transitions, pagination, named shifts, closures and a bounded expiry worker.
