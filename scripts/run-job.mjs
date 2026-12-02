// Runs a scheduled job's Edge Function on demand, e.g. `npm run job import-polls`.
// Uses the local Supabase stack unless SUPABASE_URL and SUPABASE_SECRET_KEY are set.

import { execSync } from 'node:child_process';

const job = process.argv[2];
if (!job) {
  console.error('Usage: npm run job <function-name>');
  process.exit(1);
}

const local = () => JSON.parse(execSync('npx supabase status -o json', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const url = process.env.SUPABASE_URL ?? 'http://127.0.0.1:54321';
const key = process.env.SUPABASE_SECRET_KEY ?? local().SECRET_KEY;

const response = await fetch(`${url}/functions/v1/${job}`, { method: 'POST', headers: { apikey: key } });
console.log(response.status, JSON.stringify(await response.json(), null, 2));
