import { readFile } from "node:fs/promises";
import { neon } from "@neondatabase/serverless";

const sql = neon(process.env.DATABASE_URL);
const text = await readFile(new URL("../schema.sql", import.meta.url), "utf8");
for (const statement of text.split(";").map((part) => part.trim()).filter(Boolean)) await sql.query(statement);
console.log("schema ready");
