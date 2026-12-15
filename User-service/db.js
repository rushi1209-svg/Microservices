// PostgreSQL connection pool, configured from environment variables.
// The pool is created lazily so importing this module never opens a connection.
const { Pool } = require("pg");

let pool;

function getPool() {
  if (!pool) {
    pool = new Pool({
      host: process.env.DB_HOST,
      port: Number(process.env.DB_PORT || 5432),
      database: process.env.DB_NAME,
      user: process.env.DB_USER,
      password: process.env.DB_PASSWORD,
      max: 5,
      connectionTimeoutMillis: 3000,
      idleTimeoutMillis: 30000
    });
  }
  return pool;
}

function query(text, params) {
  return getPool().query(text, params);
}

async function end() {
  if (pool) {
    await pool.end();
    pool = undefined;
  }
}

module.exports = { query, end };
