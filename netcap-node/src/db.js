import pg from 'pg';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
export const pool = new pg.Pool({
  connectionString: process.env.NETCAP_DSN || 'postgresql://postgres:postgres@127.0.0.1:5433/telecomm',
});

export async function initSchema() {
  const sql = readFileSync(join(here, '..', 'sql', 'schema.sql'), 'utf8');
  await pool.query(sql);
}

export const q = (text, params) => pool.query(text, params).then(r => r.rows);
