const request = require("supertest");
const app = require("../app");

describe("Order Service API", () => {
  test("GET / should return service status", async () => {
    const response = await request(app).get("/");

    expect(response.statusCode).toBe(200);
    expect(response.text).toBe("Order Service Running");
  });

  test("GET /orders should return orders", async () => {
    const response = await request(app).get("/orders");

    expect(response.statusCode).toBe(200);
    expect(response.body).toEqual([
      { id: 101, product: "Laptop" },
      { id: 102, product: "Mouse" }
    ]);
  });
});
