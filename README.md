# Real-Time Vocabulary Quiz

A real-time quiz application built with Rails (ActionCable) + React (Vite).

## Tech Stack

| Layer | Technology |
|-------|-----------|
| Backend | Ruby on Rails 8.1, ActionCable (WebSocket) |
| Frontend | React 19, TypeScript, Vite, Tailwind CSS |
| Database | PostgreSQL |
| Cache / PubSub | Redis |

## Prerequisites

- Ruby 3.3.6
- Node.js 18+
- PostgreSQL
- Redis

## Setup

### 1. Clone the repo

```bash
git clone <repo-url>
cd quiz-app
```

### 2. Backend

```bash
cd backend
bundle install
rails db:create db:migrate
```

### 3. Frontend

```bash
cd frontend
npm install
```

## Running the App

From the **root** directory (`quiz-app/`), start everything with a single command:

```bash
make dev
```

This starts:
- **Backend** → `http://localhost:3000`
- **Frontend** → `http://localhost:5173`

Press `Ctrl+C` to stop both processes.

---

Or run them separately:

```bash
# Terminal 1 – backend
cd backend && bundle exec rails server -p 3000

# Terminal 2 – frontend
cd frontend && npm run dev
```

## Running Tests

### Backend (RSpec)

```bash
cd backend
bundle exec rspec
```

Run a specific file:

```bash
bundle exec rspec spec/channels/quiz_channel_spec.rb
```

### Frontend (Vitest)

```bash
cd frontend
npm test
```

Run in watch mode during development:

```bash
npm run test:watch
```

## Project Structure

```
quiz-app/
├── backend/          # Rails API + ActionCable
│   ├── app/
│   │   ├── channels/ # QuizChannel (WebSocket)
│   │   └── models/
│   ├── spec/         # RSpec tests
│   └── config/
├── frontend/         # React + Vite
│   └── src/
│       └── App.tsx
├── docs/             # Requirements & design docs
├── Makefile          # `make dev` starts everything
└── README.md
```
