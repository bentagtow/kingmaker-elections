// Imports national 2028 primary polls from Wikipedia into the polls tables.
// Usage: SUPABASE_SECRET_KEY=... node scripts/import-polls.mjs
// Wikipedia content is CC BY-SA; each poll keeps its source page URL for attribution.

import { createClient } from '@supabase/supabase-js';

const PAGES = {
  D: 'Nationwide opinion polling for the 2028 Democratic Party presidential primaries',
  R: 'Nationwide opinion polling for the 2028 Republican Party presidential primaries',
};
const USER_AGENT = 'KingmakerFantasyElections/0.1 (polling import script)';
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

const supabase = createClient(
  process.env.SUPABASE_URL ?? 'http://127.0.0.1:54321',
  process.env.SUPABASE_SECRET_KEY
);

const cellText = (html) =>
  html
    .replace(/<sup[\s\S]*?<\/sup>/g, '')
    .replace(/<br\s*\/?>/g, ' ')
    .replace(/<[^>]+>/g, '')
    .replace(/&#160;|&nbsp;/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/\s+/g, ' ')
    .trim();

const normalize = (name) => name.toLowerCase().normalize('NFD').replace(/[^a-z]/g, '');

// "November 14–16, 2026" or "Oct 30 – Nov 2, 2026" -> the last day of fieldwork.
function endDate(text) {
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

async function fetchPage(title) {
  const params = new URLSearchParams({ action: 'parse', page: title, prop: 'text', formatversion: '2', format: 'json' });
  const response = await fetch(`https://en.wikipedia.org/w/api.php?${params}`, {
    headers: { 'User-Agent': USER_AGENT },
  });
  if (!response.ok) throw new Error(`Wikipedia request failed: ${response.status}`);
  return (await response.json()).parse.text;
}

// Each poll table has a header row of candidates. Rows with fewer cells than the header are
// alternate versions of the poll above (rowspan); only the first version is kept.
function parsePolls(html) {
  const polls = [];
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
      const results = [];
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

const { data: race } = await supabase.from('races').select('id').eq('name', '2028 President').single();
const { data: people } = await supabase.from('people').select('id, full_name');
const personByName = new Map(people.map((p) => [normalize(p.full_name), p.id]));
const unmatched = new Set();
let pollCount = 0;
let resultCount = 0;

for (const [party, title] of Object.entries(PAGES)) {
  const sourceUrl = `https://en.wikipedia.org/wiki/${encodeURIComponent(title.replaceAll(' ', '_'))}`;
  const polls = parsePolls(await fetchPage(title));

  for (const poll of polls) {
    const results = poll.results
      .map(({ name, pct }) => ({ personId: personByName.get(normalize(name)), name, pct }))
      .filter((r) => r.personId || (!/^(other|undecided|none|someone else)/i.test(r.name) && unmatched.add(r.name) && false));
    if (results.length === 0) continue;

    const { data: saved, error } = await supabase
      .from('polls')
      .upsert(
        {
          poll_key: [party, poll.pollster, poll.endDate, poll.population ?? ''].join('|'),
          race_id: race.id,
          party_code: party,
          pollster: poll.pollster,
          end_date: poll.endDate,
          sample_size: poll.sampleSize,
          population: poll.population,
          source_url: sourceUrl,
          imported_at: new Date().toISOString(),
        },
        { onConflict: 'poll_key' }
      )
      .select('id')
      .single();
    if (error) throw error;

    const { error: resultsError } = await supabase.from('poll_results').upsert(
      results.map((r) => ({ poll_id: saved.id, person_id: r.personId, pct: r.pct })),
      { onConflict: 'poll_id,person_id' }
    );
    if (resultsError) throw resultsError;

    pollCount++;
    resultCount += results.length;
  }
}

console.log(`Imported ${pollCount} polls with ${resultCount} results.`);
if (unmatched.size) console.log(`Not on the candidate list (skipped): ${[...unmatched].sort().join(', ')}`);
