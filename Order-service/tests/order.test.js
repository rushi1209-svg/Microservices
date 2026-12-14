const request = require("supertest");

jest.mock("../db", () => ({ query: jest.fn(), end: jest.fn() }));

const db = require("../db");
const app = require("../app");

describe("Order Service API", () => {
  beforeEach(() => {
    db.query.mockReset();
    jest.spyOn(console, "error").mockImplementation(() => {});
  });

  afterEach(() => {
    console.error.mockRestore();
  });

  test("GET / should return service status", async () => {
    const response = await request(app).get("/");

    expect(response.statusCode).toBe(200);
    expect(response.text).toBe("Order Service Running");
  });

  test("GET /orders should return orders from the database", async () => {
    const orders = [
      { id: 1, userId: 1, product: "Laptop", quantity: 1, amount: 99.5, createdAt: "2026-12-14T00:00:00.000Z" },
      { id: 2, userId: 2, product: "Mouse", quantity: 2, amount: 15, createdAt: "2026-12-14T01:00:00.000Z" }
    ];
    db.query.mockResolvedValue({ rows: orders });

    const response = await request(app).get("/orders");

    expect(response.statusCode).toBe(200);
    expect(response.body).toEqual(orders);
    expect(db.query).toHaveBeenCalledWith(
      expect.stringContaining("FROM orders")
    );
  });

  test("GET /orders should return 500 when the database fails", async () => {
    db.query.mockRejectedValue(new Error("connection refused"));

    const response = await request(app).get("/orders");

    expect(response.statusCode).toBe(500);
    expect(response.body).toEqual({ error: "Unable to load orders" });
  });

  test("GET /health should report database up", async () => {
    db.query.mockResolvedValue({ rows: [{ "?column?": 1 }] });

    const response = await request(app).get("/health");

    expect(response.statusCode).toBe(200);
    expect(response.body).toEqual({ status: "ok", database: "up" });
  });

  test("GET /health should return 503 when the database is down", async () => {
    db.query.mockRejectedValue(new Error("connection refused"));

    const response = await request(app).get("/health");

    expect(response.statusCode).toBe(503);
    expect(response.body).toEqual({ status: "degraded", database: "down" });
  });
});
