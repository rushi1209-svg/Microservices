# Superset content

`orders-overview/` is the "Orders overview" dashboard exported from Superset
(`GET /api/v1/dashboard/export/`): 7 charts, the `orders_enriched` virtual dataset
and the read-only `appdb` connection. Database passwords are masked (`XXXXXXXXXX`),
so the real one is supplied on import.

## Import

```
cd superset && zip -r orders-overview.zip orders-overview   # or Compress-Archive on Windows
# Superset UI: Dashboards > Import > pick the zip > enter the superset_ro password
```
The password is `superset-ro-password` in the `postgres-credentials` secret:
`kubectl -n database get secret postgres-credentials -o jsonpath='{.data.superset-ro-password}' | base64 -d`

Through the API, post the zip to `/api/v1/dashboard/import/` with form fields
`passwords={"databases/App_DB_appdb_read-only.yaml":"<password>"}` and `overwrite=true`.

## Re-export after changing the dashboard

`GET /api/v1/dashboard/export/?q=[<dashboard id>]` (admin token), unzip over `orders-overview/`.
