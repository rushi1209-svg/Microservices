// PLACEHOLDER processor. Not a real consumer: it does not talk to Kafka.
// It only honours the chart's contract so the platform can be exercised end to end:
//   GET /healthz  -> 200
//   GET /metrics  -> Prometheus text with the metric names the dashboards use
// Set STUB_SIMULATE=true to generate fake traffic (for dashboard demos only).
const http = require('http');

const app = process.env.KAFKA_CONSUMER_GROUP || 'stub';
const port = Number(process.env.PORT || 8080);
const counters = { ok: 0, error: 0, dlq: 0 };

if (process.env.STUB_SIMULATE === 'true') {
  setInterval(() => {
    const n = 5 + Math.floor(Math.random() * 10);
    for (let i = 0; i < n; i++) counters[Math.random() < 0.02 ? 'error' : 'ok']++;
    if (Math.random() < 0.1) counters.dlq++;
  }, 1000).unref();
}

const metrics = () =>
  [
    '# TYPE consumer_messages_processed_total counter',
    `consumer_messages_processed_total{app="${app}",result="ok"} ${counters.ok}`,
    `consumer_messages_processed_total{app="${app}",result="error"} ${counters.error}`,
    '# TYPE consumer_dlq_messages_total counter',
    `consumer_dlq_messages_total{app="${app}"} ${counters.dlq}`,
    '',
  ].join('\n');

http
  .createServer((req, res) => {
    if (req.url === '/healthz') {
      res.writeHead(200, { 'Content-Type': 'text/plain' }).end('ok');
    } else if (req.url === '/metrics') {
      res.writeHead(200, { 'Content-Type': 'text/plain; version=0.0.4' }).end(metrics());
    } else {
      res.writeHead(404).end();
    }
  })
  .listen(port, () => console.log(`${app} stub listening on ${port}`));
