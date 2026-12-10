const express = require("express");

const app = express();

app.get("/", (req, res) => {
  res.send("Order Service Running");
});

app.get("/orders", (req, res) => {
  res.json([
    { id: 101, product: "Laptop" },
    { id: 102, product: "Mouse" }
  ]);
});

module.exports = app;

if (require.main === module) {
  app.listen(3001, () => {
    console.log("Order Service Started");
  });
}
