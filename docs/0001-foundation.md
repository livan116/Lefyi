# ADR 1 · Mobile and identity boundary

Start from an empty workspace. Use Flutter Material 3, Riverpod, go_router and Dio. NestJS owns authorization in a modular monolith. Use reviewed PostgreSQL SQL for transaction settings and policies. Keep ordinary persistence behind Prisma. A local demo uses ephemeral credentials with synthetic identities. No provider fallback, payment or external delivery. Use the verified issuer and subject pair as the identity key.

## Threat model before implementation

Device → API → pooled database. Treat every branch ID and role claim as hostile. Derive grants at request time, isolate rows by principal under a restricted role, use composite keys, and deny revoked scopes. Scope selection is a preference only. Cancel requests on session disposal. No credentials in diagnostics or URLs. Reject demo access outside isolated development. Require managed MFA and revocation before live use.

Before expanding the boundary, test staff fraud and escalation with delegated limits and append-only audit, booking races with exclusion constraints, forged or replayed payment events with signature checks and durable deduplication. Quarantine uploads, neutralize spreadsheet formulas, restrict notification content and consent, moderate public listings. Keep these surfaces closed until controls and §10 tests pass.
