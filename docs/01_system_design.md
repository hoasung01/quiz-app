# System Design — Real-Time Vocabulary Quiz

## 1. Architecture Overview

The system has three main parts that work together:

```
[ Browser / React App ]
        ↕  WebSocket (live, two-way connection)
[ Rails Server + ActionCable ]
        ↕                    ↕
   [ Redis ]           [ PostgreSQL ]
  live scores &         quiz questions
  session state         & answers stored
```

- **Browser** — what users see and interact with
- **Rails Server** — the brain; handles connections, checks answers, calculates scores
- **Redis** — a fast in-memory store that keeps the live leaderboard up to date
- **PostgreSQL** — the permanent database that stores quizzes and questions

---

## 2. How Each Part Works

### Browser (React App)
The interface users open in their browser. It shows:
- A **join form** to enter a name and quiz code
- The **question** with four answer choices (A / B / C / D)
- A **live leaderboard** on the side that updates instantly when anyone answers
- An **activity feed** showing who joined, who answered, and how many points they earned

The browser stays connected to the server via a **WebSocket** — a persistent two-way connection, like a phone call that stays open instead of making a new call every time.

### Rails Server (ActionCable)
Manages every client connection in real time. When a user does something:
1. Validates their quiz code against the database
2. Checks if they've already answered (no double submissions)
3. Calculates their score (+10 for correct, 0 for wrong)
4. Pushes the updated leaderboard to **every connected user at the same time**

### Redis
Acts as a scoreboard in memory — extremely fast. Stores:
- Each user's score for the current session
- A list of who has already answered (to prevent cheating)

Because it lives in memory, it's much faster than a database for live updates.

### PostgreSQL
The permanent database. Stores quiz titles, codes, and questions with their correct answers. This data doesn't change during a session — it's just read once when a quiz starts.

---

## 3. Data Flow

### Joining a Quiz
1. User enters their name and a quiz code (e.g. `QUIZ123`), then clicks **Join**
2. The browser opens a WebSocket connection to the server
3. The server checks that `QUIZ123` exists in the database
4. The server sends the current leaderboard to the new user
5. Everyone in the quiz sees a message: *"Alice joined the quiz"*

### Submitting an Answer
1. User clicks an answer (e.g. **A**)
2. The server checks: has this user already answered? If yes → show error
3. If no → compare the answer to the correct one in the database
4. Add points to Redis (+10 correct, +0 wrong)
5. Fetch the updated top 10 from Redis
6. Push the new leaderboard to **all connected users simultaneously** — no refresh needed

---

## 4. Why These Technologies?

| What | Tool | Why |
|---|---|---|
| Server | Ruby on Rails 8 | Has built-in real-time support (ActionCable); fast to build with |
| Real-time connection | WebSocket | Keeps a live connection open so the server can push updates instantly |
| Frontend | React + TypeScript | Makes it easy to build interactive UIs that update automatically |
| Live scores | Redis | Extremely fast; built for leaderboard-style operations |
| Permanent data | PostgreSQL | Reliable, well-understood database for storing quizzes and questions |

### Key Trade-offs

**Why Redis instead of the main database for scores?**
The leaderboard updates every time anyone submits an answer. Redis handles this in under a millisecond. Hitting the main database that frequently would slow everything down under load.

**What's the limitation right now?**
The current version supports one question per quiz. The foundation is already in place to support multiple questions — it just needs the sequencing logic added on top.
