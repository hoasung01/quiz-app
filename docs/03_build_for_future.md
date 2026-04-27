# Build For the Future

## 1. Scalability

### Current design

- **ActionCable with Redis adapter** — all broadcasts go through Redis pub/sub. Multiple Puma processes or multiple server instances can run simultaneously; Redis acts as the shared message bus. Adding a second Rails server behind a load balancer requires no code changes.
- **Redis Sorted Sets for leaderboard** — `ZINCRBY` and `ZREVRANGE` are O(log N). With thousands of participants per quiz, leaderboard reads and writes remain sub-millisecond regardless of participant count.
- **Stateless channel logic** — `QuizChannel` holds no in-memory state. All session state (`question_index`, `answered`, `leaderboard`) lives in Redis. Any Puma thread can handle any WebSocket connection.

### Scaling to many quiz sessions

Each quiz session uses its own Redis key namespace (`leaderboard:<code>`, `question_index:<code>`, etc.). Adding more sessions adds more keys — no shared mutable state between sessions. Redis can handle millions of keys with no degradation.

### Bottlenecks and trade-offs

| Bottleneck | Impact | Mitigation |
|---|---|---|
| Single Redis instance | All quizzes share one Redis | Redis Cluster or Redis Sentinel for HA |
| ActionCable WebSocket connections | Each connection holds a thread | Increase Puma threads; use Falcon or Iodine for async I/O |
| PostgreSQL quiz/question reads | Queried once on subscribe | Cached in `@ordered_questions` per connection; add Rails.cache for cross-connection sharing |

---

## 2. Performance

### What's optimized today

- **No database queries per answer** — `submit_answer` reads the current question from `@ordered_questions` (memoized in memory for the connection lifetime). Only the initial `subscribed` call queries PostgreSQL.
- **Redis atomic operations** — `ZINCRBY` is atomic; no race condition when two users submit simultaneously. `SET NX EX` for the advance lock eliminates double-advancement without a database transaction.
- **Client-side timer** — offloads timer tick computation to the browser. The server only receives one `next_question` call per question (lock-guarded), not a continuous heartbeat.

### Under heavy load

- Puma's thread pool limits concurrent WebSocket connections per process. For high concurrency (10,000+ simultaneous connections), run multiple Puma processes behind a load balancer, all sharing the same Redis.
- Leaderboard is fetched from Redis on every `submit_answer`. For very large sessions (1,000+ users answering simultaneously), batch the broadcast: debounce leaderboard updates to once per 500ms instead of once per answer.

---

## 3. Reliability

### Error handling implemented

**`LeaderboardService` — Redis failures:**
All Redis calls are wrapped in a `with_redis` helper that rescues `Redis::BaseError`, logs the error, and returns a safe default:

| Method | Failure default | Rationale |
|---|---|---|
| `top` | `[]` | Show empty leaderboard rather than crash |
| `already_answered?` | `false` | Allow the answer through; duplicate submission is a minor inconsistency, blocking all answers is worse |
| `current_question_index` | `0` | Fall back to first question |
| `acquire_advance_lock` | `false` | Prevent advancement when Redis is unavailable; quiz pauses rather than double-advancing |
| `add_score`, `mark_answered` | `nil` | Silent no-op; score is lost but quiz continues |

**`QuizChannel` — unexpected errors:**
`submit_answer` and `next_question` rescue `StandardError`, log the error, and return cleanly. The WebSocket connection stays open; only the current action fails silently rather than crashing the channel.

**`subscribed` — invalid quiz code:**
`rescue ActiveRecord::RecordNotFound` → `reject` closes the subscription cleanly and triggers the client's `rejected()` callback, which shows an inline error to the user.

### What's not handled (known limitations)

- **Redis restart mid-session** — scores and question index are lost. The quiz would restart from question 0 with empty leaderboard. Mitigation: persist final scores to PostgreSQL at `quiz_end`.
- **WebSocket reconnect** — if a client disconnects and reconnects, they receive the current question again (correct), but their `hasAnswered` state is reset on the client and they could answer twice. Mitigation: track answered status server-side per connection identity.

---

## 4. Maintainability

### Architecture decisions

- **`LeaderboardService` encapsulates all Redis logic** — `QuizChannel` never calls Redis directly. If Redis is replaced (e.g., with a database-backed store), only `LeaderboardService` needs to change.
- **`TIME_LIMIT` constant in `QuizChannel`** — changing the timer duration requires editing one line.
- **TypeScript interfaces on the frontend** — `Question`, `LeaderboardEntry`, `Message` make the WebSocket message contract explicit. Any backend payload change causes a type error at compile time rather than a silent runtime bug.
- **Test coverage** — 50 backend examples (models, service, channel) and 23 frontend tests. New developers can refactor with confidence.

### What makes the code easy to extend

- Adding a new question type (e.g., free-text) requires adding a new message type in `broadcast_question` and a new handler in `received()` — no other code changes.
- Adding authentication requires only updating `ApplicationCable::Connection` — the rest of the channel logic is unchanged.
- Supporting multiple simultaneous quiz sessions requires no code changes — the key namespacing already handles it.

---

## 5. Monitoring and Observability

### What to monitor

| Signal | What it tells you | Tool |
|---|---|---|
| WebSocket connection count | Active quiz participants | Puma stats, `ActionCable.server.connections.count` |
| Redis memory usage | Leaderboard + session key growth | Redis `INFO memory`, Datadog / Prometheus |
| Redis command latency | Leaderboard update speed under load | Redis `SLOWLOG`, Datadog Redis integration |
| Rails log lines tagged `[QuizChannel]` and `[LeaderboardService]` | Error rate, Redis failures | Logstash / Splunk / Papertrail |
| `/up` health endpoint | Rails process alive | Load balancer health check (already configured via `get "up"`) |

### Logging already in place

All Redis errors are logged with structured context:
```
[LeaderboardService] Redis error for quiz QUIZ123: Connection refused
[QuizChannel] submit_answer error (quiz=QUIZ123): ...
```

These log lines are greppable by quiz code, making it easy to trace issues for a specific session.

### What to add for production

- **Structured logging (JSON)** — use `lograge` gem to output Rails logs as JSON. Enables log aggregation and alerting on error rate spikes.
- **Redis health check in `/up`** — extend the health endpoint to ping Redis and return 500 if unreachable, so the load balancer can route around a broken instance.
- **ActionCable connection metrics** — periodically log `ActionCable.server.connections.count` to track concurrent WebSocket usage over time.
- **Error tracking** — integrate Sentry or Honeybadger to capture and alert on `StandardError` rescues in the channel.
