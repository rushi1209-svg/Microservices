const express = require("express");

const app = express();

app.get("/", (req, res) => {
  res.send("User Service Running");
});

app.get("/users", (req, res) => {
  res.json([
    { id: 1, name: "John" },
    { id: 2, name: "Alice" }
  ]);
});

module.exports = app;

if (require.main === module) {
  app.listen(3000, () => {
    console.log("User Service Started");
  });
}
