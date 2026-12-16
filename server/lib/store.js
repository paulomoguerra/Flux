import { neon } from "@neondatabase/serverless";
import { KEEP_DAYS, MAX_EVENTS_PER_DAY } from "./events.js";

const connect = () => neon(process.env.DATABASE_URL);

/** Saves a batch while the day has room. One that arrives twice, because its first answer was lost, is kept and counted once. */
export async function store(batch, sql = connect()) {
  const count = batch.events.length;
  const [{ accepted }] = await sql`
    with known as (
      select 1 from batches where batch = ${batch.batch}::uuid
    ), room as (
      insert into daily (day, events) select current_date, ${count}::int where not exists (select 1 from known)
      on conflict (day) do update set events = daily.events + excluded.events
      where daily.events + excluded.events <= ${MAX_EVENTS_PER_DAY}
      returning day
    ), saved as (
      insert into batches (batch, day, session, version, revision, system, events)
      select ${batch.batch}::uuid, day, ${batch.session}::uuid, ${batch.version}, ${batch.revision}, ${batch.system}::int,
             ${JSON.stringify(batch.events)}::jsonb from room
      returning id
    )
    select exists (select 1 from known) or exists (select 1 from saved) as accepted`;
  return accepted;
}

/** Runs every day, so old data goes away even when nothing new arrives. */
export async function clean(sql = connect()) {
  await sql`delete from batches where day < current_date - ${KEEP_DAYS}::int`;
  await sql`delete from daily where day < current_date - ${KEEP_DAYS}::int`;
}
