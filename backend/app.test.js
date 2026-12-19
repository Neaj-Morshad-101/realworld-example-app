const request = require("supertest");
const { sequelize } = require("./models");
const { app, state } = require("./app");

afterAll(() => sequelize.close());

describe("operational endpoints", () => {
  afterEach(() => {
    jest.restoreAllMocks();
    state.ready = false;
  });

  test("GET /healthz returns 200", async () => {
    const res = await request(app).get("/healthz");
    expect(res.status).toBe(200);
    expect(res.body).toEqual({ status: "ok" });
  });

  test("GET /readyz returns 503 until startup finished", async () => {
    const res = await request(app).get("/readyz");
    expect(res.status).toBe(503);
  });

  test("GET /readyz returns 200 when ready and DB reachable", async () => {
    state.ready = true;
    jest.spyOn(sequelize, "authenticate").mockResolvedValue();
    const res = await request(app).get("/readyz");
    expect(res.status).toBe(200);
  });

  test("GET /readyz returns 503 when DB unreachable", async () => {
    state.ready = true;
    jest.spyOn(sequelize, "authenticate").mockRejectedValue(new Error("down"));
    const res = await request(app).get("/readyz");
    expect(res.status).toBe(503);
  });

  test("GET /metrics exposes Prometheus metrics with route labels", async () => {
    await request(app).get("/api/does-not-exist");
    const res = await request(app).get("/metrics");
    expect(res.status).toBe(200);
    expect(res.headers["content-type"]).toMatch(/text\/plain/);
    expect(res.text).toMatch(/process_cpu_seconds_total/);
    expect(res.text).toMatch(
      /http_requests_total\{method="GET",route="\*",status_code="404",app="realworld-backend"\} 1/,
    );
  });
});
