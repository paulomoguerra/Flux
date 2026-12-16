import { receive } from "../lib/events.js";
import { store } from "../lib/store.js";

export const POST = (request) => receive(request, store);
