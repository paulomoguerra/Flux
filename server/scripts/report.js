// Usage: node scripts/report.js [days]. Prints counts only.
import { neon } from "@neondatabase/serverless";

const days = Number(process.argv[2] ?? 1);
if (!Number.isInteger(days) || days < 1 || days > 90) throw new Error("days must be 1 to 90");
const sql = neon(process.env.DATABASE_URL);
const [totals] = await sql`
  select count(*)::int as batches, count(distinct session)::int as sessions, coalesce(sum(jsonb_array_length(events)), 0)::int as events
  from batches where day > current_date - ${days}::int`;
const problems = await sql`
  select version, revision, e->>'event' as event, e->>'operation' as operation, e->>'status' as status, e->>'code' as code,
         count(*)::int as times, count(distinct session)::int as sessions
  from batches, jsonb_array_elements(events) e
  where day > current_date - ${days}::int and e->>'status' in ('failed', 'uncertain', 'retry', 'clarification')
  group by 1, 2, 3, 4, 5, 6 order by times desc limit 60`;
const times = await sql`
  select e->>'event' as event, e->>'operation' as operation, count(*)::int as times,
         round(percentile_cont(0.5) within group (order by (e->>'ms')::int))::int as median_ms,
         round(percentile_cont(0.95) within group (order by (e->>'ms')::int))::int as p95_ms
  from batches, jsonb_array_elements(events) e
  where day > current_date - ${days}::int and e ? 'ms' group by 1, 2 order by times desc limit 40`;
console.log(JSON.stringify({ days, ...totals, problems, times }, null, 2));
