// Shared plumbing for scheduled jobs: secret-key check, an elevated client, and the job_runs log.

import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.119.0';

function secretKey() {
  const keys = Deno.env.get('SUPABASE_SECRET_KEYS');
  if (keys) return JSON.parse(keys).default as string;
  return Deno.env.get('SUPABASE_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
}

// Jobs run with the secret key, so they bypass row-level security. Only callers holding that key may start one.
export function runJob(job: string, work: (supabase: SupabaseClient) => Promise<Record<string, unknown>>) {
  return async (req: Request) => {
    const key = secretKey();
    if (!key || req.headers.get('apikey') !== key) {
      return new Response('Unauthorized', { status: 401 });
    }

    const supabase = createClient(Deno.env.get('SUPABASE_URL')!, key, { auth: { persistSession: false } });
    const { data: run } = await supabase.from('job_runs').insert({ job }).select('id').single();

    try {
      const details = await work(supabase);
      await supabase
        .from('job_runs')
        .update({ status: 'succeeded', finished_at: new Date().toISOString(), details })
        .eq('id', run?.id);
      return Response.json({ status: 'succeeded', ...details });
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      await supabase
        .from('job_runs')
        .update({ status: 'failed', finished_at: new Date().toISOString(), details: { error: message } })
        .eq('id', run?.id);
      return Response.json({ status: 'failed', error: message }, { status: 500 });
    }
  };
}
