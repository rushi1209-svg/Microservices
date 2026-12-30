# User-service

Express API listening on port **3000**, backed by PostgreSQL.

| Route | Response |
|---|---|
| `GET /` | Service banner |
| `GET /health` | `200 {status:"ok"}` when the database answers, `503` otherwise |
| `GET /users` | List of users |

Database settings come from `DB_HOST`, `DB_PORT` (default 5432), `DB_NAME`, `DB_USER`, `DB_PASSWORD`.

```
npm ci
npm test
```
