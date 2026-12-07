The HTTP API of the Bije server: the one the iPhone, Mac, web and Android apps use, open to any script or client.

This description is generated from the server's code (`utoipa`): every route comes from the router itself, request bodies and parameters from the handlers' types, response bodies from the types they return. The tests also check that every route said to need a token refuses a request without one, and that every example is the exact shape of a real answer (`contract/fixtures/`). It is served as JSON at `/openapi.json` and laid out at `/docs/api`.

## Getting started

1. An account comes with an invitation code (`POST /auth/register`); then `POST /auth/login` with the name and password creates a device and returns its `token`.
2. Send that token with every request: `Authorization: Bearer <token>`. It does not expire; `POST /auth/logout` or revoking the device ends it.
3. `GET /sync?since=0` returns the whole visible state (users, conversations, members, latest messages) and a `cursor`; `GET /sync?since=<cursor>` then returns the changes.
4. `GET /ws` (WebSocket, same header) sends a `poke` frame at every change: then call `/sync` again.

```
curl -s https://bije.pariente.org/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"display_name":"Léa","password":"…","device_name":"My script"}'

curl -s 'https://bije.pariente.org/sync?since=0' -H 'Authorization: Bearer <token>'
```

## Conventions

- JSON in UTF-8, except uploads (`multipart/form-data`), the media themselves, the calendar (`text/calendar`) and HTML pages.
- Ids are lowercase UUIDs. Times are RFC 3339 in UTC (`2026-09-30T14:03:22.123456Z`), with a fraction of a second of varying length, sometimes none.
- Every key of an answer is present, `null` when it has no value; the few exceptions are marked optional.
- The API only changes by addition: a client ignores the keys, event types and values it does not know. An older server may not send a recent key: read it as `null` or `false`.
- A conversation's messages are ordered by `seq` (1, 2, 3… without gaps), not by `created_at`.
- A send carries a `client_id` the client picks (a UUID): sending the same request again creates no duplicate, the answer is then 200 instead of 201.
- Texts written for people (system lines, notifications, command answers) are in French.

## Errors

Every error is `{"error":{"code":"…","message":"…"}}` (`ErrorBody`). The `message`, in English, is for logs: branch on `code` and the HTTP status (`ErrorCode`). Unreadable JSON gives 400, readable JSON of the wrong shape 422, both with `bad_request`. Only the agents' OAuth and MCP routes follow their own standards.

## AI agents

An assistant (Claude, ChatGPT, Cursor…) does not use this API but the MCP server `/mcp`, with OAuth 2.1: see « AI agents ».
