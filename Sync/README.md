# KeepsakeSync

Takes the locations the phone has saved to the server, right away with a connection and later without one. Depends only on Foundation and SQLite.

1. The tracker saves a location on the phone, as it does today.
2. `Outbox` copies it into a queue on disk, if the person was sharing with at least one group when it was measured.
3. `SyncEngine` sends the newest first and removes a location only when the server has answered for it. Sending one twice does no harm.

Sharing switches and "delete my history" wait in the same queue and always go before locations.

## How the app connects it

`Tracking/Join` does this:

- **Locations:** implement `LocationFeed` on top of the tracker's saved history.
- **Sign-in:** implement `TokenSource` with the Supabase client. It must only return a token for the account it is asked for.
- **On launch:** `OutboxFolder.open()`, one `Server` with `PlainRequests.fetch()`, one `SyncEngine`, one `PhoneSync`. Then `signedIn(as:)`.
- **When something is saved, and whenever iOS wakes the app:** `PhoneSync.wake()`.
- **Before signing out:** `signedOut()`. **After clearing the phone's history:** `historyCleared(at:)`.
- **Screens:** `Groups` for people, days, invites and trips; `SyncEngine.setSharing` for the sharing switch; `SyncEngine.statuses()` for what is still waiting.

## Tests

`swift test` covers the queue with a pretend server and clock. `DatabaseTests` runs the same client against the real database functions:

```sh
psql -f Tests/local-database.sql keepsake   # only for a plain Postgres, which lacks Supabase's own parts
python3 Tests/local-server.py 'postgresql://postgres@127.0.0.1:5432/keepsake'
KS_SHIM=http://127.0.0.1:5480 swift test --filter DatabaseTests
```

The server also signs people in: any address with the code 123456. It is for tests on one computer and nothing else.

It needs a fresh local database with every file in `supabase/migrations`, and the accounts `ana` and `ben` from `Support.swift` in `auth.users`.
