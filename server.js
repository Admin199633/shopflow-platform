const express = require('express');
const { Pool } = require('pg');
const redis = require('redis');
const amqp = require('amqplib');
const promClient = require('prom-client');

const app = express();
app.use(express.json());

// ── Prometheus metrics ──────────────────────────────────────
const register = new promClient.Registry();
promClient.collectDefaultMetrics({ register });

const httpRequestDuration = new promClient.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Duration of HTTP requests in seconds',
  labelNames: ['method', 'route', 'status_code'],
  buckets: [0.1, 0.3, 0.5, 0.7, 1, 3, 5, 7, 10],
  registers: [register],
});

const httpRequestsTotal = new promClient.Counter({
  name: 'http_requests_total',
  help: 'Total number of HTTP requests',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

// Middleware: record metrics
app.use((req, res, next) => {
  const end = httpRequestDuration.startTimer();
  res.on('finish', () => {
    const labels = { method: req.method, route: req.path, status_code: res.statusCode };
    end(labels);
    httpRequestsTotal.inc(labels);
  });
  next();
});

// ── DB / Cache / Queue connections ──────────────────────────
const pool = new Pool({
  host: process.env.DB_HOST || 'postgres',
  port: process.env.DB_PORT || 5432,
  database: process.env.DB_NAME || 'shopflow',
  user: process.env.DB_USER || 'shopflow',
  password: process.env.DB_PASSWORD,
  max: 20,
  idleTimeoutMillis: 30000,
});

const redisClient = redis.createClient({
  url: `redis://${process.env.REDIS_HOST || 'redis'}:${process.env.REDIS_PORT || 6379}`,
});

let mqChannel = null;

async function connectMQ() {
  try {
    const conn = await amqp.connect(
      process.env.RABBITMQ_URL || 'amqp://shopflow:shopflow@rabbitmq:5672'
    );
    mqChannel = await conn.createChannel();
    await mqChannel.assertQueue('orders', { durable: true });
    console.log('✅ RabbitMQ connected');
  } catch (err) {
    console.error('❌ RabbitMQ connection failed:', err.message);
    setTimeout(connectMQ, 5000);
  }
}

// ── Routes ───────────────────────────────────────────────────
app.get('/health', async (req, res) => {
  const checks = { status: 'ok', timestamp: new Date().toISOString(), checks: {} };
  try {
    await pool.query('SELECT 1');
    checks.checks.postgres = 'ok';
  } catch { checks.checks.postgres = 'error'; checks.status = 'degraded'; }

  try {
    await redisClient.ping();
    checks.checks.redis = 'ok';
  } catch { checks.checks.redis = 'error'; }

  checks.checks.rabbitmq = mqChannel ? 'ok' : 'error';
  res.status(checks.status === 'ok' ? 200 : 503).json(checks);
});

app.get('/metrics', async (req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

app.get('/products', async (req, res) => {
  const cached = await redisClient.get('products:all').catch(() => null);
  if (cached) return res.json({ source: 'cache', data: JSON.parse(cached) });

  const { rows } = await pool.query('SELECT * FROM products ORDER BY created_at DESC LIMIT 50');
  await redisClient.setEx('products:all', 60, JSON.stringify(rows)).catch(() => {});
  res.json({ source: 'db', data: rows });
});

app.post('/orders', async (req, res) => {
  const { product_id, quantity, user_id } = req.body;
  if (!product_id || !quantity || !user_id) {
    return res.status(400).json({ error: 'product_id, quantity, user_id required' });
  }

  const { rows } = await pool.query(
    'INSERT INTO orders (product_id, quantity, user_id, status) VALUES ($1,$2,$3,$4) RETURNING *',
    [product_id, quantity, user_id, 'pending']
  );
  const order = rows[0];

  if (mqChannel) {
    mqChannel.sendToQueue('orders', Buffer.from(JSON.stringify(order)), { persistent: true });
  }

  res.status(201).json(order);
});

// ── Bootstrap ─────────────────────────────────────────────────
async function start() {
  await redisClient.connect().catch(err => console.error('Redis error:', err.message));
  await connectMQ();

  const PORT = process.env.PORT || 3000;
  app.listen(PORT, () => console.log(`🚀 Backend listening on :${PORT}`));
}

start();
