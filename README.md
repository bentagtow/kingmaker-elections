# Kingmaker Fantasy Elections

SUMMARY: 

It's fantasy football... for US Elections. 

This app will give users the opportunity to draft their very own team of political candidates! Join leagues and compete against other users, with the goal being to draft the most successful candidates. With a customizable scoring system, you can choose how you reward league points, including things like candidacy declarations, primary wins, and simply staying in the race. Gather a group of your political-junkie friends or compete against strangers. 

Notes:  
- We don't pick sides, we just draft them! While this app is politics-based, we are non-partisan.
- This is a free-to-play app with no money involved. 

## Tech stack

- **App:** Expo / React Native with Expo Router (iOS, Android and web), TypeScript
- **Backend:** Supabase (Postgres, auth, realtime), with game rules in Postgres functions and row-level security
- **Tests:** pgTAP database tests, plus lint and typecheck, run by GitHub Actions on every pull request

## Run it locally

### What you need

- [Node.js](https://nodejs.org) 22
- [Docker Desktop](https://www.docker.com/products/docker-desktop/), running. The local database runs in Docker.

### First-time setup

1. Install dependencies:

   ```bash
   npm install
   ```

2. Start the local database. The first run downloads the Supabase images, which takes a few minutes. It applies every migration and loads the candidate list.

   ```bash
   npx supabase start
   ```

3. Tell the app where the database is. Copy the example file:

   ```bash
   cp .env.example .env.local
   ```

   Then set `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `.env.local` to the **Publishable** key shown by:

   ```bash
   npx supabase status
   ```

4. Optional: load the latest primary polls from Wikipedia, which improve the draft rankings:

   ```bash
   npm run job import-polls
   ```

   This calls the same Edge Function that runs on a schedule (see [Scheduled jobs](#scheduled-jobs)).

### Start the app

```bash
npx expo start --web
```

Open **http://localhost:8081**.

To run on a phone or simulator instead, run `npx expo start` and follow the prompts (press `i` for the iOS simulator, which needs Xcode, or scan the QR code with Expo Go).

### Signing in locally

Sign-in uses an emailed code. Locally, no real email is sent: enter any address, then open the local mail catcher at **http://127.0.0.1:54324** to read the code.

### Stopping and resetting

```bash
npx supabase stop       # stop the database (data is kept)
npx supabase db reset   # wipe and rebuild the database from migrations and seed data
```

## Scheduled jobs

Data imports run as Supabase Edge Functions (`supabase/functions/`). A `pg_cron` schedule calls each one through `pg_net`, and every run is logged in the `job_runs` table, which only admins can read.

| Job | Schedule | What it does |
|---|---|---|
| `import-polls` | Daily, 11:00 UTC | Imports national primary polls from Wikipedia |

The schedule needs two Vault secrets: where the functions live and a secret key to call them with. Without them, scheduled runs fail quietly, while `npm run job` still works.

**Locally** (once, and again after `npx supabase db reset`), put the **Secret** key from `npx supabase status` into this SQL and run it in Studio's SQL editor at http://127.0.0.1:54323:

```sql
select vault.create_secret('http://kong:8000', 'project_url');
select vault.create_secret('<secret key>', 'secret_key');
```

**On a hosted project**, run the same SQL with `https://<project-ref>.supabase.co` and a secret key from the dashboard (Project Settings, API Keys), then deploy the functions:

```bash
npx supabase functions deploy import-polls
```

## Useful commands

| Command | What it does |
|---|---|
| `npm run web` | Start the app in the browser |
| `npm run lint` | Lint |
| `npm run typecheck` | TypeScript check |
| `npm run test:db` | Run the database tests (needs `npx supabase start`) |
| `npm run job <name>` | Run a scheduled job now, e.g. `npm run job import-polls` |
| `npm run seed:generate` | Rebuild `supabase/seed.sql` from the candidate list |
| `npm run seed:match` | Look up candidates on Wikidata for review |

## Project layout

```
src/app/              Screens (Expo Router: every file is a route)
src/components/       Shared UI components
src/lib/              Supabase client and generated database types
supabase/migrations/  Database schema, access rules and game logic
supabase/tests/       pgTAP database tests
supabase/seed.sql     Seed data (generated)
scripts/              Seed, Wikidata and poll import scripts
```

## Data sources

- Candidate details: [Wikidata](https://www.wikidata.org) (CC0)
- Primary polls: Wikipedia's 2028 national primary polling pages (CC BY-SA). Each imported poll keeps its source link.
