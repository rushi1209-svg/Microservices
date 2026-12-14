const request = require("supertest");

jest.mock("../db", () => ({ query: jest.fn(), end: jest.fn() }));

const db = require("../db");
const app = require("../app");

describe("User Service API", () => {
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
    expect(response.text).toBe("User Service Running");
  });

  test("GET /users should return users from the database", async () => {
    const users = [
      { id: 1, name: "John" },
      { id: 2, name: "Alice" }
    ];
    db.query.mockResolvedValue({ rows: users });

    const response = await request(app).get("/users");

    expect(response.statusCode).toBe(200);
    expect(response.body).toEqual(users);
    expect(db.query).toHaveBeenCalledWith(
      expect.stringContaining("FROM users")
    );
  });

  test("GET /users should return 500 when the database fails", async () => {
    db.query.mockRejectedValue(new Error("connection refused"));

    const response = await request(app).get("/users");

    expect(response.statusCode).toBe(500);
    expect(response.body).toEqual({ error: "Unable to load users" });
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
