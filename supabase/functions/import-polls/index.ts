// Imports national 2028 primary polls from Wikipedia into the polls tables. Runs daily on a schedule.
// Wikipedia content is CC BY-SA; each poll keeps its source page URL for attribution.

import { runJob } from '../_shared/jobs.ts';

const PAGES: Record<string, string> = {
  D: 'Nationwide opinion polling for the 2028 Democratic Party presidential primaries',
  R: 'Nationwide opinion polling for the 2028 Republican Party presidential primaries',
};
const USER_AGENT = 'KingmakerFantasyElections/0.1 (polling import job)';
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const NOT_A_CANDIDATE = /^(other|undecided|none|someone else)/i;

type Poll = {
  pollster: string;
  endDate: string;
  sampleSize: number | null;
  population: string | null;
  results: { name: string; pct: number }[];
};

const cellText = (html: string) =>
  html
    .replace(/<sup[\s\S]*?<\/sup>/g, '')
    .replace(/<br\s*\/?>/g, ' ')
    .replace(/<[^>]+>/g, '')
    .replace(/&#160;|&nbsp;/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/\s+/g, ' ')
    .trim();

const normalize = (name: string) => name.toLowerCase().normalize('NFD').replace(/[^a-z]/g, '');

// "November 14–16, 2026" or "Oct 30 – Nov 2, 2026" -> the last day of fieldwork.
function endDate(text: string) {
  const year = text.match(/(\d{4})(?!.*\d{4})/)?.[1];
  if (!year) return null;
  const words = text.slice(0, text.lastIndexOf(year)).toLowerCase();
  let month = -1;
  let monthAt = -1;
  MONTHS.forEach((m, i) => {
    const at = words.lastIndexOf(m);
    if (at > monthAt) [month, monthAt] = [i, at];
  });
  if (month < 0) return null;
  const days = words.slice(monthAt).match(/\d{1,2}/g);
  const day = days ? Number(days[days.length - 1]) : new Date(Number(year), month + 1, 0).getDate();
  return `${year}-${String(month + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

async function fetchPage(title: string) {
  const params = new URLSearchParams({ action: 'parse', page: title, prop: 'text', formatversion: '2', format: 'json' });
  const response = await fetch(`https://en.wikipedia.org/w/api.php?${params}`, {
    headers: { 'User-Agent': USER_AGENT },
  });
  if (!response.ok) throw new Error(`Wikipedia request failed: ${response.status}`);
  return (await response.json()).parse.text as string;
}

// Each poll table has a header row of candidates. Rows with fewer cells than the header are
// alternate versions of the poll above (rowspan); only the first version is kept.
function parsePolls(html: string) {
  const polls: Poll[] = [];
  for (const table of html.match(/<table class="wikitable[\s\S]*?<\/table>/g) ?? []) {
    const rows = (table.match(/<tr[\s\S]*?<\/tr>/g) ?? []).map((row) =>
      (row.match(/<t[hd][\s\S]*?<\/t[hd]>/g) ?? []).map(cellText)
    );
    const header = rows[0] ?? [];
    if (header[0] !== 'Poll source') continue;

    for (const cells of rows.slice(1)) {
      if (cells.length !== header.length) continue;
      const date = endDate(cells[1]);
      if (!date) continue;
      const results: Poll['results'] = [];
      header.slice(3).forEach((name, i) => {
        const pct = Number.parseFloat(cells[i + 3]);
        if (!Number.isNaN(pct) && /%/.test(cells[i + 3])) results.push({ name, pct });
      });
      polls.push({
        pollster: cells[0],
        endDate: date,
        sampleSize: Number.parseInt(cells[2].replace(/,/g, ''), 10) || null,
        population: cells[2].match(/\((\w+)\)/)?.[1] ?? null,
        results,
      });
    }
  }
  return polls;
}

Deno.serve(
  runJob('import-polls', async (supabase) => {
    const { data: race, error: raceError } = await supabase
      .from('races')
      .select('id')
      .eq('name', '2028 President')
      .single();
    if (raceError) throw raceError;
    const { data: people, error: peopleError } = await supabase.from('people').select('id, full_name');
    if (peopleError) throw peopleError;

    const personByName = new Map(people.map((p) => [normalize(p.full_name), p.id as string]));
    const unmatched = new Set<string>();
    let pollCount = 0;
    let resultCount = 0;

    for (const [party, title] of Object.entries(PAGES)) {
      const sourceUrl = `https://en.wikipedia.org/wiki/${encodeURIComponent(title.replaceAll(' ', '_'))}`;

      // Keep polls with at least one candidate we track, one row per poll key.
      const polls = new Map<string, { poll: Poll; results: { personId: string; pct: number }[] }>();
      for (const poll of parsePolls(await fetchPage(title))) {
        const results = [];
        for (const { name, pct } of poll.results) {
          const personId = personByName.get(normalize(name));
          if (personId) results.push({ personId, pct });
          else if (!NOT_A_CANDIDATE.test(name)) unmatched.add(name);
        }
        const key = [party, poll.pollster, poll.endDate, poll.population ?? ''].join('|');
        if (results.length > 0 && !polls.has(key)) polls.set(key, { poll, results });
      }
      if (polls.size === 0) continue;

      const { data: saved, error } = await supabase
        .from('polls')
        .upsert(
          [...polls].map(([key, { poll }]) => ({
            poll_key: key,
            race_id: race.id,
            party_code: party,
            pollster: poll.pollster,
            end_date: poll.endDate,
            sample_size: poll.sampleSize,
            population: poll.population,
            source_url: sourceUrl,
            imported_at: new Date().toISOString(),
          })),
          { onConflict: 'poll_key' }
        )
        .select('id, poll_key');
      if (error) throw error;

      const idByKey = new Map(saved.map((row) => [row.poll_key as string, row.id as string]));
      const results = [...polls].flatMap(([key, { results }]) =>
        results.map((r) => ({ poll_id: idByKey.get(key), person_id: r.personId, pct: r.pct }))
      );
      const { error: resultsError } = await supabase.from('poll_results').upsert(results, { onConflict: 'poll_id,person_id' });
      if (resultsError) throw resultsError;

      pollCount += polls.size;
      resultCount += results.length;
    }

    return { polls: pollCount, results: resultCount, not_on_candidate_list: [...unmatched].sort() };
  })
);
