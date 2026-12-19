const client = require("prom-client");

const register = new client.Registry();
register.setDefaultLabels({ app: "realworld-backend" });
client.collectDefaultMetrics({ register });

const httpRequestDuration = new client.Histogram({
  name: "http_request_duration_seconds",
  help: "Duration of HTTP requests in seconds",
  labelNames: ["method", "route", "status_code"],
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5],
  registers: [register],
});

const httpRequestsTotal = new client.Counter({
  name: "http_requests_total",
  help: "Total number of HTTP requests",
  labelNames: ["method", "route", "status_code"],
  registers: [register],
});

const httpRequestsInFlight = new client.Gauge({
  name: "http_requests_in_flight",
  help: "Number of HTTP requests currently being served",
  registers: [register],
});

const OPERATIONAL_PATHS = new Set(["/metrics", "/healthz", "/readyz"]);

// Use the matched Express route pattern (e.g. /api/articles/:slug) as the
// label, never the raw URL, to keep label cardinality bounded.
const routeLabel = (req) => {
  if (req.route && req.route.path) {
    const path = req.route.path === "/" ? "" : req.route.path;
    return `${req.baseUrl}${path}` || "/";
  }
  return "unmatched";
};

const metricsMiddleware = (req, res, next) => {
  if (OPERATIONAL_PATHS.has(req.path)) return next();

  httpRequestsInFlight.inc();
  const end = httpRequestDuration.startTimer();
  res.on("finish", () => {
    const labels = {
      method: req.method,
      route: routeLabel(req),
      status_code: res.statusCode,
    };
    end(labels);
    httpRequestsTotal.inc(labels);
    httpRequestsInFlight.dec();
  });
  next();
};

const metricsHandler = async (req, res) => {
  res.set("Content-Type", register.contentType);
  res.end(await register.metrics());
};

module.exports = { register, metricsMiddleware, metricsHandler };
