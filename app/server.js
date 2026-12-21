const express = require("express");
const { Pool } = require("pg");

const app = express();
const port = Number(process.env.PORT || 3000);
const host = process.env.HOST || "0.0.0.0";

// ALB is the public entry point and forwards X-Forwarded-* headers.
app.set("trust proxy", 1);

const pool = new Pool({
  host: process.env.PGHOST,
  port: Number(process.env.PGPORT || 5432),
  database: process.env.PGDATABASE || "appdb",
  user: process.env.PGUSER || "appuser",
  password: process.env.PGPASSWORD,
  ssl:
    process.env.PGSSL === "false"
      ? false
      : { rejectUnauthorized: false },
  connectionTimeoutMillis: 5000,
});

const seedRows = [
  ["ALB is in front", "Public traffic reaches the API through the load balancer on port 80."],
  ["Express is running", "The private API is serving health checks on port 3000."],
  ["RDS connection works", "The app can query Postgres from the private compute subnet."],
];

async function seedDatabase() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS notes (
      id SERIAL PRIMARY KEY,
      title TEXT NOT NULL UNIQUE,
      body TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
  `);

  for (const [title, body] of seedRows) {
    await pool.query(
      `
        INSERT INTO notes (title, body)
        VALUES ($1, $2)
        ON CONFLICT (title) DO NOTHING
      `,
      [title, body]
    );
  }
}

app.get("/", (_req, res) => {
  res.json({
    service: "express-api",
    health: "/health",
    database: "/health/db",
  });
});

app.get("/health", (_req, res) => {
  res.json({
    status: "ok",
    service: "express-api",
    uptime_seconds: Math.round(process.uptime()),
  });
});

app.get("/health/db", async (_req, res) => {
  try {
    await seedDatabase();
    const result = await pool.query(
      "SELECT id, title, body, created_at FROM notes ORDER BY id"
    );
    const timestamp = await pool.query("SELECT NOW() AS now");

    res.json({
      status: "ok",
      database: "connected",
      timestamp: timestamp.rows[0].now,
      data: result.rows,
    });
  } catch (err) {
    res.status(503).json({
      status: "error",
      database: "unreachable",
      message: err.message || err.code || "Database connection failed",
    });
  }
});

app.listen(port, host, () => {
  console.log(`listening on ${host}:${port}`);
});
