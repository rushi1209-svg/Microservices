const express = require("express");
const db = require("./db");

const app = express();

app.get("/", (req, res) => {
  res.send("User Service Running");
});

app.get("/health", async (req, res) => {
  try {
    await db.query("SELECT 1");
    res.json({ status: "ok", database: "up" });
  } catch (err) {
    res.status(503).json({ status: "degraded", database: "down" });
  }
});

app.get("/users", async (req, res) => {
  try {
    const { rows } = await db.query(
      "SELECT id, name FROM users ORDER BY id"
    );
    res.json(rows);
  } catch (err) {
    console.error("GET /users failed:", err.message);
    res.status(500).json({ error: "Unable to load users" });
  }
});

module.exports = app;

if (require.main === module) {
  const server = app.listen(3000, () => {
    console.log("User Service Started");
  });

  // Close HTTP server and DB pool on shutdown so rolling updates are clean.
  const shutdown = () => server.close(() => db.end().finally(() => process.exit(0)));
  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
}
