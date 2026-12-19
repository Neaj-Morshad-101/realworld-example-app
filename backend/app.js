const express = require("express");
const cors = require("cors");
const { sequelize } = require("./models");
const errorHandler = require("./middleware/errorHandler");
const { metricsMiddleware, metricsHandler } = require("./middleware/metrics");

const usersRoutes = require("./routes/users");
const userRoutes = require("./routes/user");
const articlesRoutes = require("./routes/articles");
const profilesRoutes = require("./routes/profiles");
const tagsRoutes = require("./routes/tags");

// Readiness is false until the DB schema has been synced (see index.js) and
// flips back to false when the process starts shutting down, so Kubernetes
// stops routing traffic to a pod before it exits (zero-downtime rollouts).
const state = { ready: false };

const app = express();
app.disable("x-powered-by");
app.use(cors());
app.use(express.json());
app.use(metricsMiddleware);

// ---- Operational endpoints (not part of the RealWorld API) ----
// Liveness: the process is up and the event loop responds.
app.get("/healthz", (req, res) => res.json({ status: "ok" }));

// Readiness: the app finished startup and the database is reachable.
app.get("/readyz", async (req, res) => {
  if (!state.ready) {
    return res.status(503).json({ status: "starting" });
  }
  try {
    await sequelize.authenticate();
    res.json({ status: "ready" });
  } catch (error) {
    res.status(503).json({ status: "database unavailable" });
  }
});

// Prometheus scrape endpoint.
app.get("/metrics", metricsHandler);

// ---- RealWorld API ----
if (process.env.NODE_ENV === "production") {
  app.use(express.static("../frontend/build"));
} else {
  app.get("/", (req, res) => res.json({ status: "API is running on /api" }));
}
app.use("/api/users", usersRoutes);
app.use("/api/user", userRoutes);
app.use("/api/articles", articlesRoutes);
app.use("/api/profiles", profilesRoutes);
app.use("/api/tags", tagsRoutes);
app.get("*", (req, res) =>
  res.status(404).json({ errors: { body: ["Not found"] } }),
);
app.use(errorHandler);

module.exports = { app, state };
