const request = require("supertest");
const app = require("../app");

describe("User Service API", () => {
  test("GET / should return service status", async () => {
    const response = await request(app).get("/");

    expect(response.statusCode).toBe(200);
    expect(response.text).toBe("User Service Running");
  });

  test("GET /users should return users", async () => {
    const response = await request(app).get("/users");

    expect(response.statusCode).toBe(200);
    expect(response.body).toEqual([
      { id: 1, name: "John" },
      { id: 2, name: "Alice" }
    ]);
  });
});
