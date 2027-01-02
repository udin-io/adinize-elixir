# adinize

Elixir SDK for the adinize server events API. Your server reports
conversions to adinize, which attributes them to the ad click and forwards
them to Meta, TikTok and Google Ads.

Personal data leaves your server only as SHA-256 hashes.

## Install

```elixir
def deps do
  [{:adinize, "~> 0.4"}]
end
```

Create a secret key on your pixel's page in adinize, and keep it on your
server:

```elixir
# config/runtime.exs
config :adinize,
  secret_key: System.fetch_env!("ADINIZE_SECRET_KEY"),
  default_country: "EG"
```

## Send an event

```elixir
Adinize.track("Purchase",
  event_id: "order_10482",
  user: [email: " Jane@Example.com ", phone: "0100 123 4567"],
  data: [value: 129.5, currency: "EGP", order_id: "10482"]
)
#=> {:ok, %Adinize.Result{event_id: "order_10482", status: :accepted, errors: []}}
```

- `email`, `phone`, `first_name`, `last_name` and `street_address` are
  hashed before sending. `data:` goes as given, so any key in it, at any
  depth, named `*email*`, `*phone*`, `first_name`, `last_name` or
  `street_address` is refused with the key's path.
- `page_url` goes without its query string and fragment, which can hold an
  email or a token (`#access_token=...`). Pass `query_string: true` to keep
  both. A user name and password in the URL never go.
- `event_id` defaults to a UUIDv4 and `event_time` to now. Send your order
  number as `event_id` so a retry never counts twice: the server answers
  `:duplicate` for an `event_id` it already holds from a server event.
- Phones become E.164 before hashing. A local number takes
  `default_country`'s code; one without a `+`, a `00` prefix or a default
  country is left out. Arabic-Indic digits work, and for EG, SA, AE, GB and
  JO a `0` written after the country code is dropped.
- `phone:` sends two hashes of the same E.164 number: `phone_hash` (with the
  `+`, read by Google Ads and TikTok) and `phone_digits_hash` (digits only,
  the form Meta matches). A number with no E.164 form sends neither.
- Pre-hashed keys (`email_hash:`, `phone_hash:`, `phone_digits_hash:`,
  `first_name_hash:`, `last_name_hash:`, `street_address_hash:`) take 64
  lowercase hex characters. The SDK cannot derive one phone hash from the
  other, so pass both `phone_hash:` and `phone_digits_hash:`. With only
  `phone_hash:`, Google and TikTok match the phone and Meta does not.
  `phone:` beside either pre-hashed phone key is `INVALID_OPTION`.
- `platform_event_names: [tiktok: "Contact"]` sends Meta or TikTok its own
  name instead of adinize's mapping. Your pixel's Forwarding settings still
  match on the event name you pass to `track/2`, and revenue follows it.
  A renamed event no longer deduplicates against a browser event with the
  same `event_id`, since the platforms match on name and `event_id`. Only
  `meta` and `tiktok` are accepted; the server refuses a name over 50
  characters (Unicode code points).
- `Adinize.track_many/2` sends up to 100 events in one request.
- `result.warnings` lists each field a platform needs and the event lacks,
  with the platform's name. The event is stored, and that platform is
  likely to refuse it.

## Send an app event

An event that happens in your mobile app takes `app:`. The SDK sends it
with `action_source` `app`, and adinize forwards it as an app event instead
of a web one.

```elixir
Adinize.track("Purchase",
  event_id: "fund_42",
  app: [
    os: :ios,
    os_version: "17.4",
    advertiser_tracking_enabled: true,
    bundle_id: "com.example.app",
    app_version: "3.2.0",
    app_store_id: "6443210987"
  ],
  user: [email: "a@b.co", madid: "6D92078A-8246-4BA4-AE5B-76104861E7DC", anon_id: "inst_9f2"],
  data: [value: 500, currency: "EGP"]
)
```

- `os` (`:ios` or `:android`), `os_version` and `advertiser_tracking_enabled`
  are required. A missing one, or a bad `os`, is `INVALID_OPTION` and nothing
  is sent. The other fields are `application_tracking_enabled`, `att_status`
  (`:authorized`, `:denied`, `:not_determined`, `:restricted` or
  `:not_applicable`), `bundle_id`, `app_version`, `app_store_id`,
  `device_model`, `locale`, `timezone` and `carrier`. Each string is 1 to 128
  characters (Unicode code points); an unknown key is refused by name.
- `user:` takes `madid` (IDFA or GAID), `idfv`, `anon_id` (your install id),
  `gbraid` and `wbraid`. They go as given, never hashed, and only with
  `app:`; without it they are `INVALID_OPTION`. Send `madid` only when the
  user allowed tracking: adinize drops it, and never stores it, when
  `advertiser_tracking_enabled` is `false`.
- Your pixel's page in adinize says which platforms receive app events and
  what each one needs.

From a Phoenix controller, add the visitor cookie, Meta's and TikTok's
cookies, the IP and the User-Agent:

```elixir
Adinize.track("Purchase", Adinize.Plug.context(conn) ++ [event_id: order.id])
```

## Hashing

The SDK hashes these fields with SHA-256 before the request leaves your
server. It trims and lowercases text first, as Meta's customer information
rules say.

| Field | Hashed from |
|---|---|
| `email` | the trimmed, lowercased address |
| `phone` | the E.164 digits (see the phone rule above); Meta gets them without the `+` |
| `first_name`, `last_name` | the trimmed, lowercased name |
| `street_address` | the trimmed, lowercased text |

A field that is empty after trimming, or a phone that cannot become E.164,
is left out of the request. IP address, User-Agent, the `_fbc` and `_fbp`
cookies, and the `_ttp` cookie (as `ttp:`) go as given: Meta and TikTok
match them unhashed.
`Adinize.Hash` exposes each function if you need a hash elsewhere.

## Deduplicate with the browser pixel

When the adinize pixel in the browser and your server both report the same
purchase, give both the same `event_id`, and use the same event name. The
platforms keep one of the two: Meta and TikTok merge a browser and a server
event that share `event_id` within 48 hours.

Your server call carries the order number the browser event carries as
its `event_id`:

```elixir
Adinize.track("Purchase", event_id: "order_10482", data: [value: 129.5, currency: "EGP"])
```

Your pixel's page in adinize shows how to send an `event_id` from the
browser. When the browser event arrives first, your server event answers
`:accepted` and its data takes the browser event's place, unless adinize
already sent the browser event on. Pass the browser's `visitor_id` too:
only then does adinize keep the browser event's cookies, IP, User-Agent and
consent where your server event has none.

A retry from your server is safe: adinize answers `:duplicate` for an
`event_id` its pixel already holds from a server event.

## Erase a person

When a customer asks you to forget them, remove them from every audience
of your pixel, on every platform:

```elixir
Adinize.erase([[email: "jane@example.com", phone: "0100 123 4567"]])
#=> {:ok, 1}
```

- Each person takes `email`, `phone`, `email_hash`, `phone_hash` and
  `phone_digits_hash`. The SDK hashes them as `track/2` does, so the hashes
  match the events you sent. `phone:` sends both phone hashes.
- One call takes 1 to 100 people. More than 100 is `TOO_MANY_PEOPLE`.
  A blank email, a phone with no E.164 form, a field named twice, or
  `email` beside `email_hash` is `INVALID_OPTION`, because sending the rest
  would erase the person only in part. Either way nothing is sent.
- adinize removes each person at the audiences' next update, within 15
  minutes, and deletes its copy of their hashes. It answers the same
  whether or not it knew the person, so sending again is safe. Stored
  events stay until they expire after 90 days, and a later event adds the
  person back.
- Each person counts as one event against your pixel's rate limit. A 429 or a 503 comes
  back with `retry_after`; pass `retry: true` to wait it out, as for
  `track/2`.
- A key of a paused or archived pixel still erases.

## Results and errors

Every call returns a value and never raises.

| You get | When |
|---|---|
| `{:ok, %Adinize.Result{status: :accepted}}` | stored |
| `{:ok, %Adinize.Result{status: :duplicate}}` | the pixel already held this `event_id` from a server event |
| `{:ok, %Adinize.Result{status: :rejected, errors: [...]}}` | the server refused this event, with reasons |
| `{:error, %Adinize.Error{status: 401, code: "INVALID_KEY"}}` | the key is missing, unknown or revoked |
| `{:error, %Adinize.Error{status: 429, retry_after: 12}}` | wait 12 seconds, then send the same events again |
| `{:error, %Adinize.Error{status: 503, code: "UNAVAILABLE", retry_after: 10}}` | nothing was stored; wait 10 seconds, then send the same events again |
| `{:error, %Adinize.Error{code: "INVALID_OPTION"}}` | a malformed option; nothing was sent |
| `{:ok, 2}` from `erase/2` | the server took both people |
| `{:error, %Adinize.Error{status: 422, code: "INVALID_REQUEST", errors: [...]}}` from `erase/2` | the server refused these fields; no value is echoed |

`Adinize.Error` lists every code. `track/2` does not retry unless you pass
`retry: true` (see below).

## Sending in the background

A developer who does not want a web request to wait on adinize adds a
batcher to the supervision tree and sends asynchronously:

```elixir
children = [{Adinize.Batcher, flush_interval: 1_000, max_batch: 100}]

Adinize.track_async("Purchase",
  event_id: "order_10482",
  data: [value: 129.5, currency: "EGP"]
)
#=> :ok
```

- Sends every `flush_interval` ms (default 1,000) or at `max_batch`
  events (default 100, capped at 100). Past `max_queue` (default 10,000)
  it drops the newest event and emits telemetry, rather than growing
  memory without bound. Once a request fails and waits to be sent again, its
  events count toward `max_queue` until they are sent or dropped. Events in
  their first request do not count.
- On a 429 or a 503 it waits `Retry-After` (falling back to the same backoff
  as other 5xx answers when the server gives none). The wait is read from
  adinize's own error answer, not from a gateway's error page. A `Retry-After` over 60
  seconds is not waited: the events are dropped at once. On a 503 without one,
  any other 5xx, a timeout or a transport error it backs off with jitter, up
  to 5 attempts total, the same `event_id` each time — the server answers a
  retried event `:duplicate`, never twice. A 400 or 401 is never retried.
- On a supervised stop it flushes what it holds, best effort, within
  `shutdown` ms (default 5,000). It gives up up to 500 ms earlier, so it can
  report what it drops. A chunk waiting to be sent again keeps a wait that
  ends at least 1 s before then (half of `shutdown`, when that is shorter),
  and otherwise gets one last attempt at once.
- `track/2` (sync) takes the same retry policy with `retry: true`
  (default `false`). The call takes as long as the server asks: four waits of
  60 seconds are over 4 minutes.
- Telemetry: `[:adinize, :request, :start | :stop | :exception]` around
  every event send, `[:adinize, :erasure, :start | :stop | :exception]`
  around every `erase/2` request, with `person_count`, `[:adinize, :event, :rejected]` for a rejected result, and
  `[:adinize, :event, :dropped]` when an event is dropped (queue full,
  retries exhausted, a non-retryable error, or shutdown). Metadata never
  holds the secret key, a raw personal field or the request/response —
  only ids, names and the server's own field/code/message strings.

## The secret key

The SDK never logs the key and never puts it in an error or in its own
telemetry. The batcher keeps the key, `base_url` and `req_options` where
printing its state or a crash report does not show them. Req starts its own
pool for `connect_options`, and that pool keeps them readable, a proxy
password included. Finch's telemetry events carry the request headers, key
included: if your app logs Finch telemetry metadata, filter the
`authorization` header first.

## Contract

The API behind this SDK is described by one OpenAPI file:
<https://adinize.ai/api/server/v1/openapi.yaml>. `spec/server-events-v1.yaml`
holds a copy that CI compares with the live file. Docs: <https://hexdocs.pm/adinize>.

## License

MIT
