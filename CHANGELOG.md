# Changelog

## 0.4.2 (2027-01-02)

- A 503 with `Retry-After` is waited out like a 429, up to 60 seconds, under
  `retry: true` and in the batcher, so events are no longer dropped after a
  few seconds while the server asks for 10. A longer wait comes back at once.
  A 503 without a wait retries as before.
- A stop gives a chunk one last attempt at once when its wait would not end
  in time, instead of killing it while it waits.
- Events waiting to be sent again count toward `:max_queue`, so they do not
  pile up during a long outage.
- A stop now reports the events it drops, also with a `:shutdown` above
  5,000 ms. For this it gives up up to 500 ms before `:shutdown`.
- `spec/server-events-v1.yaml` matches the server's contract, which now
  documents the 503 `UNAVAILABLE` answer.

## 0.4.1 (2026-12-26)

- `Adinize.Batcher` no longer prints the secret key when its state is
  printed, when it crashes, or when its supervisor reports it. `base_url` and
  `req_options`, proxy credentials included, are hidden the same way. A call
  to the batcher that dies no longer prints the event's options. Req's own
  pool processes still keep `connect_options` readable.
- `Adinize.Batcher` options that are not a keyword list now raise
  `ArgumentError`, without printing them.
- The docs use an example app name.
- `spec/server-events-v1.yaml` matches the server's contract. It documents
  `consent.answered_at`, which this SDK does not send yet.

## 0.4.0 (2026-12-12)

- `Adinize.erase/2` removes 1 to 100 people from every audience of the
  key's pixel, on every platform. Each person takes `email`, `phone` or
  their pre-hashed keys, hashed as `track/2` hashes them. More than 100
  people is `TOO_MANY_PEOPLE`. A field that hashes to nothing, a field named
  twice, or `email` beside `email_hash` is `INVALID_OPTION`, before any
  request. It takes `retry: true`, and emits
  `[:adinize, :erasure, :start | :stop | :exception]` with `person_count`.
- `Adinize.Error` gains `errors`: the server's field errors when it refuses
  an erasure with a 422, which comes back as `INVALID_REQUEST`.
- `Adinize.Result` gains `warnings`: each field a platform needs and a
  stored event lacks. Each error and warning now names its `platform`.
- An `event_id` the pixel holds from the browser pixel now answers
  `:accepted`, and the server event's data takes its place. Only one held
  from a server event answers `:duplicate`.
- `track/2` with a `retry:` other than `true` or `false` is
  `INVALID_OPTION`. It used to raise.
- `spec/server-events-v1.yaml` matches the server's contract, which now
  documents erasures, warnings, `MISSING_FOR_PLATFORM` and app events for
  Google Ads and TikTok.

## 0.3.0 (2026-11-02)

- `Adinize.track/2` takes `app:`, for an event that happens in a mobile app.
  It sends `action_source` `app` and the `app_data` block: `os`, `os_version`
  and `advertiser_tracking_enabled` are required, and a missing or invalid
  one is `INVALID_OPTION` before any request. An unknown `app:` key is
  refused by name.
- `user:` takes the device ids `madid`, `idfv` and `anon_id` and the Google
  click ids `gbraid` and `wbraid`. They go unhashed and only with `app:`;
  without it they are `INVALID_OPTION`, as the server refuses them on a web
  event.
- `spec/server-events-v1.yaml` matches the server's contract, which now
  documents app events. A web event's body does not change.

## 0.2.0 (2026-10-24)

- Every dependency in the lock moves to its latest release, including req 0.7.5
  and plug_crypto 2.2.1 (CVE-2026-105963). The lock only affects this
  repository's own tests; the version ranges in `mix.exs` do not change, so
  move plug_crypto to 2.2.1 in your own app's lock to get the fix.
- `page_url` loses its fragment as well as its query string unless you pass
  `query_string: true`, and always loses a user name and password in the
  URL. This matches adinize-js; a fragment can hold `#access_token=...`.
- A 429 whose `Retry-After` is over 60 seconds comes back as the error
  instead of being waited out, under `retry: true` and in the batcher. A
  `Retry-After` of 60 or less is still waited.

## 0.1.2 (2026-10-03)

- `Adinize.track/2` takes `platform_event_names:`, the name Meta or TikTok
  gets instead of adinize's mapping, such as `[tiktok: "Contact"]` for a
  `Lead`. A platform other than `meta` or `tiktok`, an empty name or a
  name that is not a UTF-8 string is `INVALID_OPTION`, as is a platform
  named twice.
- A struct passed as `user:`, `consent:` or `data:` is `INVALID_OPTION`.
  It used to raise; under `track_async/2` the raise crashed the batcher,
  which lost the events it held.
- `spec/server-events-v1.yaml` matches the server's contract, which now
  documents `platform_event_names` and lists the standard `event_name`
  values.

## 0.1.1 (2026-10-02)

- `Adinize.Plug.context/2` reads TikTok's `_ttp` cookie and sends it as
  `user_data.ttp`, which the server forwards to TikTok. `ttp:` joins the
  plain `user` keys.
- `spec/server-events-v1.yaml` matches the server's contract, which now
  documents `ttp`.

## 0.1.0 - 2026-10-02

First release on Hex.

- `Adinize.track/2` and `Adinize.track_many/2` send events to the server
  events API and return the result for each event.
- `Adinize.Hash` and `Adinize.Phone` hash personal fields; phones become
  E.164 with a `default_country`.
- `phone:` also sends `phone_digits_hash`, the hash of the E.164 number
  without its `+`, which Meta matches; `phone_digits_hash:` joins the
  pre-hashed keys. `Adinize.Hash.phone_digits/2` computes it. `phone:` with
  a pre-hashed phone key is `INVALID_OPTION`.
- `Adinize.Plug.context/2` reads the visitor and Meta cookies, the IP and
  the User-Agent from a `Plug.Conn`.
- `Adinize.Batcher` sends `Adinize.track_async/2` events in the
  background, on a timer or at `max_batch`, with retry and a bounded
  queue. `Adinize.track/2` gains `retry: true` (default `false`), the
  same policy. Telemetry: `[:adinize, :request, :start | :stop |
  :exception]`, `[:adinize, :event, :rejected]`,
  `[:adinize, :event, :dropped]`.
