# Paseo connection and interaction contracts

Verified against installed Paseo 0.18.2 under `/Applications/Paseo.app/Contents/Resources/app.asar`:

- `node_modules/@getpaseo/server/dist/server/server/websocket-server.js`
- `node_modules/@getpaseo/server/dist/server/server/session.js`
- `node_modules/@getpaseo/server/dist/server/server/session-admission-auth.js`
- `node_modules/@getpaseo/protocol/dist/messages.js`

## Authentication and discovery

The local daemon rotates `$PASEO_HOME/local-credential` at startup. Match the owned `paseo.pid` file's loopback/listen port and user before reading the owned `0600` token. Resolve it on every connection. An explicitly supplied `PASEO_PASSWORD` takes precedence; the pet's saved password is a fallback.

Send the token in the first WebSocket frame:

```json
{"type":"hello","clientId":"paseo-pet-example","clientType":"browser","protocolVersion":1,"auth":{"kind":"localCredential","token":"<local token>"},"capabilities":{"all_providers":true,"selective_agent_timeline":true,"hello_rejection":true}}
```

For password authentication, replace `auth` with `{"kind":"password","password":"<plaintext password>"}`. Never send `daemon.auth.password` from config: it is a bcrypt hash. A `paseo.bearer.*` subprotocol is interpreted as a password, so it cannot carry the local credential. HTTP 101 precedes authentication; only the `server_info` response confirms admission. Authentication can fail with close code 4401.

`all_providers` is required to discover Pi and other plugin providers. Without it, this machine returned one legacy closed conversation instead of all 22, including the running Pi conversation. That omission, combined with incorrect local-token authentication, caused the pet's apparently empty state.

## Session transport

All requests after hello use `{"type":"session","message":{...}}`; incoming session messages carry their fields under `message.payload`.

- `fetch_agents_request`: `scope:"active"`, optional `subscribe:{subscriptionId}`, and `page:{limit,cursor?}`. Follow `pageInfo.hasMore` and `nextCursor`; preserve live updates during pagination. `active` means eligible workspaces/projects, not just running processes.
- `agent_update`: upsert or remove directory entries. `closed` does not mean archived; an unread closed conversation can still produce a review card. Quick Chat lists nonarchived conversations, including idle/closed ones.
- `agent.timeline.set_subscription.request`: replace the selected `agentIds`. With `selective_agent_timeline`, only selected conversations stream. This request without history cursors does not replay earlier messages. Current live tool activity and short assistant snippets are handled; full chat history is not loaded.
- Snapshot `pendingPermissions` restores the first outstanding request immediately. Resolution advances to the next queued request. Standalone permission events and streamed equivalents are deduplicated.

Requests are correlated by request ID, response type, and agent ID. Pending commands fail on disconnect, timeout, explicit rejection, or a competing permission decision. Connection generations prevent old socket callbacks from affecting a new connection. A single retry task rereads credentials after reconnecting.

## User actions

- Card Reply and Quick Chat target an explicit agent ID. `send_agent_message_request` waits for `send_agent_message_response.accepted`; running conversations use `activeTurnBehavior:"steer"`. Failure preserves the draft. A timeout asks the user to check the conversation before retrying because a late server acceptance is possible.
- Stop uses `cancel_agent_request`, awaiting `cancel_agent_response`. An empty message is not a stop command.
- Permission buttons send `agent_permission_response` with the request's action ID and behavior. The UI waits for the corresponding resolution, disables duplicate actions, and exposes errors. Questions open Paseo instead of guessing a structured answer shape.
- A dismissed card stays dismissed for its current turn despite tool/copy changes. A new turn or a new permission request can reappear. Opening a review card does not implicitly dismiss it. Expiry is anchored to the source update time rather than reset by every polling response.

## Verification

`DaemonAuthenticationTests` checks hello shape, plugin-provider capability, token rotation, explicit-password precedence, endpoint mismatch, and unsafe credential permissions. `DaemonConnectionTests` injects captured transport frames to check pagination/live-update races, pending permission recovery, result matching, cancellation, rejection, timeout, and stale callbacks. `PetReplyTests` checks blank/duplicate submit, retry, draft retention, stale completions, and card/turn lifecycle.

The full suite currently has 47 passing tests, including 372 original-JavaScript geometry comparisons. Runtime checks confirm authenticated discovery and live activity from the current Pi conversation. Separate labeled native UI fixtures exercise draft entry and closing the inline editor, plus request expansion/collapse with all six supplied buttons present. The fixtures use the production view classes and are terminated after checking. Existing user conversations are not sent test messages or stopped for verification.
