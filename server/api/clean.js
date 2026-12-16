import { clean } from "../lib/store.js";

/** Called daily by Vercel. It only removes what is already past its date, so an extra call changes nothing. */
export async function GET() {
  await clean();
  return new Response(null, { status: 204, headers: { "cache-control": "no-store" } });
}
