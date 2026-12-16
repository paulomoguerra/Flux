# Flux usage data receiver

Receives the anonymous usage data that people choose to share from Flux. One Vercel function, `POST /api/events`, writes to a Postgres database on Neon.

- A batch is accepted only if every field is expected and every word is a single code. One wrong field refuses the whole batch.
- The code never reads or stores the sender's address. Vercel and Neon handle the connection under their own terms.
- Each batch keeps the day it arrived, without the time. A daily job deletes batches older than 90 days.
- A request holds up to 200 events and 64 KB. A day holds up to 20,000 events, which protects the database from a flood. A Vercel Firewall rule on the project also limits each sender.
- The address is public, so anyone can send invented numbers. Use them as a hint about where to look.

```sh
npm install
npm test
vercel link
zsh scripts/with-db.sh schema     # creates the tables
vercel deploy --prod
zsh scripts/with-db.sh report 7   # counts for the last 7 days
```

`DATABASE_URL` comes from the Neon integration in the Vercel project. It is never written to this folder.
