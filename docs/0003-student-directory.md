# ADR 3 · Student directory

Keep the existing NestJS API and PostgreSQL ownership model. Store a profile for one branch, with an immutable code unique in the branch even after archival. A student may use the same phone as another student. An unverified number never identifies an account. Only a pre-existing authorized link enables a student's own view. Demo links are installed with the local migration, separate from application grants.

Owner, manager and staff may search or maintain profiles in assigned branches. Students have no directory endpoint. The API checks the principal and PostgreSQL RLS enforces row access. Search text goes in a POST body to keep names out of URLs. Sort on immutable code with a 25-record cursor. Return only the data used by the UI.

A create request has a branch, actor and idempotency key. Identical simultaneous retries return the same profile. A reused key with different data conflicts. Versioned edits take a row lock and reject stale writes. Archival and restore are separate from contact changes. A database trigger records actor, student, action, version and request ID without copying names or phones. The application has no delete grant. Before production, add verified invitations, contact correction and retention policy, and review access to contact data.
