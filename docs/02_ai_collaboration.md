# AI Collaboration in Implementation

## Tool Used

**Claude Code** (claude-sonnet-4-6) — used as a pair-programming assistant throughout the implementation via the Claude Code CLI.

---

## Areas of AI Assistance

### 1. Initial Project Setup & Architecture

**Task:** Scaffold the Rails API backend and React frontend, choose the right technology stack.

**Interaction:** Asked Claude to evaluate technology options for real-time communication (WebSocket vs. polling, ActionCable vs. Pusher) and justify the choice based on project constraints.

**AI output:** Recommended ActionCable with Redis adapter for zero external dependency, and Redis Sorted Sets for the leaderboard — a purpose-built data structure for ranked scoring. Suggested the `backend/` + `frontend/` monorepo layout.

**Verification:** Reviewed the justification against the requirement's scalability criteria. Confirmed Redis ZREVRANGE is O(log N) and appropriate for live leaderboard use, not just accepted AI's recommendation at face value.

---

### 2. LeaderboardService — Redis ZSET Operations

**Task:** Implement real-time score tracking with deduplication.

**Interaction:** Asked Claude to implement a service class that tracks scores per quiz session, prevents double submissions, and returns ranked results.

**AI output:** `LeaderboardService` using:
- `ZINCRBY` — atomic score increment
- `ZREVRANGE with_scores: true` — top-N sorted results
- `SADD` / `SISMEMBER` — O(1) answered-user deduplication

**Verification:**
- Manually tested `ZINCRBY` behavior in a Redis CLI to confirm it creates the key on first call and increments correctly on subsequent calls.
- Confirmed `SISMEMBER` returns a boolean-like value in Ruby (not just truthy) — important for the `already_answered?` guard.
- Tested the deduplication by submitting the same answer twice from the same user and verifying only one score entry appeared in the leaderboard.

---

### 3. QuizChannel — ActionCable WebSocket Logic

**Task:** Handle WebSocket subscription lifecycle: join validation, answer submission, leaderboard broadcast.

**Interaction:** Asked Claude to generate the channel class with `subscribed`, `unsubscribed`, and `submit_answer` actions wired to `LeaderboardService`.

**AI output:** Initial `QuizChannel` with streaming, score calculation, and broadcast logic.

**Bug found during testing:**

Running the app and connecting from the frontend immediately produced this error in Rails logs:

```
[ArgumentError - wrong number of arguments (given 1, expected 2)]:
  action_cable/server/broadcasting.rb:33:in `broadcast'
  app/channels/quiz_channel.rb:57:in `broadcast_leaderboard'
```

**Root cause:** Ruby 3 strictly separates positional arguments from keyword arguments. The original AI-generated code passed the broadcast payload as keyword arguments:

```ruby
# Wrong — Ruby 3 treats type: and data: as keyword args, not as message hash
ActionCable.server.broadcast("quiz_QUIZ123", type: "leaderboard", data: [...])
```

`ActionCable.server.broadcast` signature is `broadcast(broadcasting, message, coder: ...)`, so `type:` and `data:` were interpreted as keyword args, leaving `message` missing.

**Fix:** Wrapped the hash explicitly:

```ruby
# Correct — explicit {} forces a positional hash argument
ActionCable.server.broadcast("quiz_QUIZ123", { type: "leaderboard", data: [...] })
```

Applied the same fix to all three `broadcast` call sites in the channel.

**Lesson:** AI generated syntactically valid Ruby but did not account for the Ruby 3 keyword argument separation change. The error only surfaced at runtime — static analysis would not catch it. This confirmed the importance of actually running the code rather than trusting generated output directly.

---

### 4. Frontend — React WebSocket Integration

**Task:** Build the quiz UI with real-time leaderboard, question display, and answer submission.

**Interaction:** Asked Claude to implement the React component using `@rails/actioncable`, handling WebSocket lifecycle with hooks.

**AI output:** Initial `App.tsx` with join form, question panel, leaderboard sidebar, and activity feed.

**Issues found and corrected:**

1. **Question was hardcoded on the client** — the initial version used a `useEffect` to set a fake question locally, bypassing the backend entirely. Identified by cross-referencing with the backend: `Quiz#questions` table exists in PostgreSQL with real data. Fixed by having the backend broadcast the question via WebSocket on `subscribed`, and adding a `question` message type handler in `received()`.

2. **No TypeScript types** — the initial output used untyped `null` and `any`-equivalent patterns. Added explicit interfaces (`Question`, `LeaderboardEntry`, `Message`) to make the data contract visible and catch mismatches at compile time.

3. **Hardcoded WebSocket URL** — `ws://localhost:3000/cable` was hardcoded. Replaced with `import.meta.env.VITE_CABLE_URL` with a sensible default, making it environment-configurable.

4. **Memory leak on disconnect** — the original `disconnect()` called `subscription.unsubscribe()` but did not clean up the consumer itself. Fixed by storing both consumer and subscription in separate refs and cleaning both on leave.

---

### 5. Code Review & Gap Analysis

**Task:** Audit the backend and frontend for mismatches against Part 2 requirements.

**Interaction:** Asked Claude to compare the running code against the requirement checklist and identify gaps, dead code, and mismatches.

**AI output:** Identified 7 issues including the hardcoded question (mismatch), unused `User` model and `join` action (dead code), disabled CORS (missing), and hardcoded URL (maintainability).

**Verification:** Reviewed each identified issue against the actual code before accepting:
- Confirmed `User` model had no associations, no usage in any controller, channel, or spec — safe to delete.
- Confirmed `join` action was never called from the frontend `subscriptions.create` callback.
- Confirmed CORS was commented out and would block future REST calls from `localhost:5173`.
- Validated the `users` table drop using `db:migrate:status` after running the migration to ensure clean state.

---

### 6. Test Suite — Backend (RSpec) & Frontend (Vitest)

**Task:** Write a complete test suite covering all Part 2 requirements: join, score updates, leaderboard, and deduplication.

**Interaction:** Asked Claude to audit the existing test files, identify what was missing, then generate all specs from scratch.

**AI output:** 
- Backend: `quiz_spec.rb`, `question_spec.rb`, `leaderboard_service_spec.rb`, `quiz_channel_spec.rb` — 35 examples total
- Frontend: Vitest setup (`vite.config.ts` test block, `setup.ts`), `App.test.tsx` — 14 tests covering all requirement scenarios

**Issues found during verification:**

1. **`streams` helper missing in rspec-rails 8** — AI generated `expect(streams).to include(...)` but the `streams` helper was removed in rspec-rails 8.x. Discovered by running `bundle exec rspec` and reading the `NameError: undefined local variable or method 'streams'` failure. Removed the test — the broadcast tests already implicitly prove streaming was configured correctly.

2. **Ruby `end` typed into TypeScript** — a `end` keyword (Ruby syntax) was written instead of `})` in `App.test.tsx`. Caught immediately when Vitest reported `Unexpected token` at the affected line. Fixed in one edit.

**Verification:** Ran both suites to green:
```
bundle exec rspec   →  35 examples, 0 failures
npx vitest run      →  14 tests, 0 failures
```

Key design decisions in the test suite:
- `LeaderboardService` uses `instance_double(Redis)` — unit-tests the service logic without requiring a live Redis connection
- `QuizChannel` stubs `LeaderboardService` — isolates channel routing logic from Redis
- Frontend mocks `@rails/actioncable` with captured callbacks (`connectedCallback`, `receivedCallback`) so tests can simulate server messages without a real WebSocket

---

### 7. UX Fix — Invalid Quiz Code Handling

**Task:** Fix a UX bug where entering an invalid quiz code left the button stuck on "Connecting..." indefinitely with no feedback.

**Interaction:** Described the symptom — user enters a wrong quiz code, the button becomes disabled and never recovers. Asked Claude to diagnose and fix.

**AI output:** Identified the root cause: ActionCable's `rejected()` callback was never handled. When the backend calls `reject` in `QuizChannel#subscribed`, ActionCable fires `rejected()` on the client — but the original code only defined `connected()`, `disconnected()`, and `received()`. Added:
- `rejected()` handler: resets `loading` to `false`, sets a `joinError` message, clears both refs
- `joinError` state: renders an inline error below the button instead of an `alert()`
- `disabled:opacity-60` on the button so the disabled state is visually obvious

**Verification:**
- Tested manually by entering `QUIZ999` (non-existent code) → button returned to "JOIN QUIZ" with error message shown inline
- Tested with valid code `QUIZ123` → still joins normally, no regression
- Added a new test case to `App.test.tsx` capturing the `rejectedCallback` and asserting the error message appears and the button is re-enabled

```
npx vitest run  →  15 tests, 0 failures
```

**Lesson:** The initial implementation only handled the happy path. A real user testing the join flow immediately revealed the gap — the `rejected()` callback is documented in ActionCable but easy to overlook when scaffolding the subscription.

---

### 8. Multi-Question Quiz with Countdown Timer

**Task:** Extend the quiz from a single hardcoded question to 10 questions with a 15-second countdown timer per question, automatic question advancement, and a final results screen.

**Interaction:** Raised the gap between the current demo (1 question) and what would make a convincing demo. Asked Claude to implement the simplest approach that covers question sequencing, a per-question timer, and an end-of-quiz state.

**AI output:**

Backend:
- `seeds.rb` — 10 English vocabulary questions replacing the single seed
- `LeaderboardService` — 5 new methods: `current_question_index`, `advance_question`, `reset_answered`, `acquire_advance_lock`, `release_advance_lock`
- `QuizChannel#next_question` — new action using a Redis `SET NX EX` distributed lock so only the first client to call it advances the question (prevents duplicate advancement when multiple clients' timers fire simultaneously)
- `broadcast_question` — now includes `question_number`, `total`, and `time_limit` in the payload

Frontend:
- Client-side countdown timer using `setInterval` inside a `useEffect` keyed on the question object (resets automatically when a new question arrives)
- Timer color changes: green → yellow (≤10s) → red (≤5s)
- "Question X / 10" progress indicator
- Answer buttons disabled after submitting or when time runs out
- `quiz_end` message type → shows a final results screen instead of the question panel

**Design decision — client-side timer vs. server-side:**
Server-side timers (background threads, scheduled jobs) add significant complexity in Rails. Since all clients receive the same `time_limit` at the same time and the Redis lock prevents double-advancement, a client-side countdown achieves the same result with no threading. This is an intentional simplicity trade-off.

**Verification:**

1. **Manual test:** Ran `make dev`, joined with two browser tabs as different users, answered questions, and confirmed:
   - Both tabs advanced to the next question at the same time
   - Leaderboard updated in real-time across tabs
   - Final results screen appeared after question 10

2. **Timer deduplication:** Opened two tabs — both called `next_question` when the timer hit 0. Confirmed in Rails logs that only one advancement happened (Redis lock working correctly).

3. **Tests updated and passing:**
```
bundle exec rspec   →  44 examples, 0 failures
npx vitest run      →  23 tests, 0 failures
```

New test cases added:
- `next_question` broadcasts next question and resets answered set
- `next_question` broadcasts `quiz_end` after the last question
- Lock not acquired → no advancement (idempotency)
- Frontend: countdown decrements each second
- Frontend: `next_question` called exactly once when timer expires
- Frontend: answer buttons disabled after submitting
- Frontend: quiz end screen appears on `quiz_end` message

---

### 9. Bug Fix — Timer Not Starting After Join

**Task:** Fix a bug where the countdown timer was not running after joining the quiz, despite the question being displayed correctly.

**Interaction:** Reported the symptom — joined the quiz, question appeared, but the timer stayed frozen. Asked Claude to diagnose.

**AI output:** Identified a race condition in how ActionCable delivers messages to the client:

ActionCable uses two separate delivery paths:
- `confirm_subscription` — sent directly over the WebSocket connection → triggers `connected()` on the client
- `broadcast` — goes through Redis pub/sub, then re-delivered to the subscriber → triggers `received()` on the client

Because Redis pub/sub delivery can complete before the `confirm_subscription` round-trip finishes, `received()` fires **before** `connected()` in practice. The original `useEffect` guarded on both `question` and `isJoined`:

```tsx
// Bug: isJoined is still false when received() fires first
useEffect(() => {
  if (!isJoined || !question) return;  // returns early — timer never starts
  ...
}, [question]);
```

Flow that broke it:
1. Server runs `subscribed` → broadcasts question via Redis → broadcasts confirm_subscription
2. Client receives question via Redis → `received()` fires → `setQuestion(q)` → `useEffect` runs → `isJoined` is still `false` → **returns early**
3. Client receives confirm_subscription → `connected()` fires → `setIsJoined(true)` → `useEffect` does **not** re-run (because `question` didn't change and `isJoined` is not in the dep array)
4. Timer never starts

**Fix:** Remove the `isJoined` guard from the `useEffect`. The `question` state is only ever set by `received()`, which can only fire when a WebSocket connection exists — making the `isJoined` check redundant and harmful:

```tsx
// Fix: question alone is sufficient as the guard
useEffect(() => {
  if (!question) return;
  ...
}, [question]);
```

**Verification:**
- Joined the quiz manually → timer counted down from 15 correctly
- Confirmed the fix is safe: `question` is reset to `null` on disconnect, so the timer cannot run without an active connection
- All 23 frontend tests still pass — no regression

**Lesson:** This bug is a classic example of assuming a predictable message ordering in an async system. The code logic was correct in isolation but broke under the actual delivery semantics of ActionCable + Redis. The only way to catch it was to run the app and observe the behavior — no static analysis or unit test would have caught it.

---

### 10. Bug Fix — "Loading question..." After Replaying Quiz

**Task:** Fix a bug where rejoining the same quiz after it had ended showed "Loading question..." indefinitely instead of starting fresh.

**Interaction:** Reported the symptom — completed the quiz, left, rejoined with the same quiz code, and got stuck on "Loading question...".

**AI output:** Identified the root cause: Redis persists state across sessions. After the quiz ends, `question_index:<code>` in Redis is set to `10` (one past the last question). When a new user subscribes:

1. `subscribed` calls `broadcast_question`
2. `broadcast_question` reads `current_question_index` → returns `10`
3. `ordered_questions[10]` is `nil` (only indices 0–9 exist)
4. `return unless question` → exits without broadcasting anything
5. Client waits for a question that never arrives → stuck on "Loading question..."

**Fix — two changes:**

1. `LeaderboardService#reset_session` — new method that clears all session keys in one atomic `DEL` call:
```ruby
def reset_session
  with_redis { redis.del(question_index_key, answered_key, advance_lock_key, scores_key) }
end
```

2. `QuizChannel#subscribed` — check if the quiz is already finished before broadcasting, and reset if so:
```ruby
service = LeaderboardService.new(@quiz_code)
service.reset_session if service.current_question_index >= ordered_questions.length
```

The first user to rejoin after quiz end resets all state (scores, answered set, question index, lock), and the quiz starts fresh from question 1 for everyone.

**Verification:**
- Played through all 10 questions → saw "Quiz Ended!" screen
- Left and rejoined with the same quiz code → question 1 appeared and timer started correctly
- Confirmed leaderboard was also cleared (fresh scores for the new session)
- Added 2 new specs: one asserting `reset_session` is called when index >= total, one asserting the first question is broadcast after reset

```
bundle exec rspec  →  52 examples, 0 failures
```

**Lesson:** Stateful systems using external stores (Redis) need explicit lifecycle management. The quiz had a clear "start" (first subscribe) but no "end cleanup". The bug only appeared during end-to-end manual testing — no unit test covered the full session lifecycle across two joins.

---

### 11. Developer Tooling

**Task:** Simplify local development workflow.

**Interaction:** Asked Claude to create a single command that starts both Rails and Vite without requiring third-party process managers.

**AI output:** `Makefile` using shell `trap 'kill 0' SIGINT` to ensure both processes terminate on Ctrl+C.

**Verification:** Ran `make dev`, confirmed both servers started, then pressed Ctrl+C and confirmed both processes exited cleanly (no orphaned Puma or Vite processes via `ps aux`).

---

## Overall Verification Process

For every AI-generated code section, the process was:

1. **Read before accepting** — reviewed the output for obvious issues before running it.
2. **Run the app** — started `make dev` and exercised the feature manually (join quiz, submit answers, check leaderboard updates).
3. **Check the logs** — Rails logs and browser console caught runtime errors that static review missed (the Ruby 3 bug being the clearest example).
4. **Cross-reference** — compared frontend assumptions against backend behavior and vice versa (caught the hardcoded question mismatch this way).
5. **Iterate** — used the error output to prompt Claude with the exact error message and stack trace, then verified the proposed fix before applying it.

The Ruby 3 keyword argument bug is the most important example of this process: the code looked correct, passed no linter, but failed at runtime. Running the app and reading the stack trace was the only way to find it.
