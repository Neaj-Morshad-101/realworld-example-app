require("dotenv").config();
const PORT = process.env.PORT || 3001;

if (!process.env.JWT_KEY) {
  console.error("JWT_KEY environment variable is required");
  process.exit(1);
}

const { sequelize } = require("./models");
const { app, state } = require("./app");

const DB_RETRIES = Number(process.env.DB_CONNECT_RETRIES || 30);
const DB_RETRY_DELAY_MS = Number(process.env.DB_CONNECT_RETRY_DELAY_MS || 2000);
// Time to keep serving after SIGTERM while the endpoint is removed from
// Service/Ingress load balancers; must be < terminationGracePeriodSeconds.
const SHUTDOWN_DELAY_MS = Number(process.env.SHUTDOWN_DELAY_MS || 5000);

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// The DB may come up after the API (compose / Kubernetes start order is not
// guaranteed), so retry instead of failing once and serving without a schema.
const initDatabase = async () => {
  for (let attempt = 1; attempt <= DB_RETRIES; attempt++) {
    try {
      await sequelize.authenticate();
      await sequelize.sync({ alter: process.env.DB_SYNC_ALTER !== "false" });
      console.log("Database connection established and schema synced");
      return;
    } catch (error) {
      console.error(
        `Database not ready (attempt ${attempt}/${DB_RETRIES}): ${error.message}`,
      );
      await sleep(DB_RETRY_DELAY_MS);
    }
  }
  throw new Error("Could not connect to the database, giving up");
};

const server = app.listen(PORT, () =>
  console.log(`Server running on http://localhost:${PORT}`),
);

initDatabase()
  .then(() => {
    state.ready = true;
  })
  .catch((error) => {
    console.error(error.message);
    process.exit(1);
  });

let shuttingDown = false;
const shutdown = async (signal) => {
  if (shuttingDown) return;
  shuttingDown = true;
  console.log(`${signal} received: failing readiness and draining connections`);
  state.ready = false;
  await sleep(SHUTDOWN_DELAY_MS);
  server.close(async () => {
    await sequelize.close().catch(() => {});
    console.log("Shutdown complete");
    process.exit(0);
  });
  // Close idle keep-alive sockets so server.close() can finish.
  server.closeIdleConnections?.();
  setTimeout(() => process.exit(1), 20000).unref();
};

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
