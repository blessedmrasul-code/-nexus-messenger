# Nexus Messenger — Database

This directory contains the database design and versioned SQL migrations for Nexus Messenger.

## Current baseline

- Database engine: PostgreSQL-compatible SQL.
- Authentication provider: deliberately not selected in this migration. `profiles.id` must use the UUID assigned by the eventual authentication system; credentials and password hashes do not belong in this schema.
- Migration entry point: `migrations/0001_initial_schema.sql`.
- Currency: **LUNARA**. Balances and ledger entries are stored as integer units (`BIGINT`); the project must define the display denomination before enabling purchases or transfers.
- Calls are outside the current scope.

## Domains in migration 0001

1. Accounts and profiles.
2. User preferences and privacy controls.
3. Contacts and blocks.
4. Direct, group, and channel conversations.
5. Membership, messages, attachments, delivery/read receipts, reactions, and pins.
6. Chat folders.
7. LUNARA wallets, immutable double-entry ledger, gift catalogue, and sent gifts.
8. User reports/moderation intake.

## Important implementation rules

- A client must never write wallet balances or ledger entries directly. Only trusted server code may create a wallet transaction.
- Every wallet transaction must contain exactly two entries whose signed integer amounts sum to zero. A deferred database constraint trigger enforces this at commit.
- New profiles receive an empty LUNARA wallet automatically.
- The server must lock affected wallet rows in a deterministic order, insert the transaction and both entries in one database transaction, and use an idempotency key for every operation. A database trigger applies each signed entry to the cached balance and rejects a negative balance.
- Ledger transactions and entries are append-only. Corrections must be represented by a compensating transaction, not by editing history.
- The cached `wallets.balance_units` value is updated by the entry trigger in the same transaction and should be periodically reconciled against the sum of ledger entries.
- Store uploaded media in object storage; `message_attachments` stores metadata and a storage key, not file bytes.
- Apply authorization on the server for every chat read/write. Being able to guess a UUID is never authorization.
- Do not claim end-to-end encryption until a reviewed cryptographic protocol and key lifecycle have actually been implemented.
- Do not store passwords, bot tokens, API keys, or raw payment credentials in these tables.

## Suggested rollout

1. Choose and configure the authentication provider and PostgreSQL host.
2. Apply migrations to a disposable development database first.
3. Add server-side repositories/services and integration tests.
4. Add row-level security or equivalent database access controls before allowing direct client database access.
5. Add later migrations for stories, polls, channel analytics, bots, Mini Apps, notification delivery, and other features as their API contracts are agreed.

## Migration policy

Never edit a migration that has already been applied to a shared environment. Add a new numbered migration instead. Test migrations against a clean database and an upgraded copy of the previous schema before release.

## Automated migration validation

Pull requests that change the database directory run against a disposable PostgreSQL 16 service in GitHub Actions. The job applies the initial migration and executes tests/0001_schema_smoke.sql.

The smoke test covers:

- automatic LUNARA wallet creation for new profiles;
- direct-chat membership, messages, and read receipts;
- balanced two-entry transfers and resulting cached balances;
- rejection of negative balances and ledger-history edits;
- case-insensitive username uniqueness;
- required titles for groups and channels.

The test seeds a starting wallet balance directly only inside the disposable CI database. Production balance changes must go through the append-only wallet ledger.
