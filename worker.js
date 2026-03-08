const amqp = require('amqplib');
const { Pool } = require('pg');

const pool = new Pool({
  host: process.env.DB_HOST || 'postgres',
  database: process.env.DB_NAME || 'shopflow',
  user: process.env.DB_USER || 'shopflow',
  password: process.env.DB_PASSWORD,
});

const QUEUE = 'orders';
const MAX_RETRIES = 3;

async function processOrder(order) {
  console.log(`📦 Processing order ${order.id} for user ${order.user_id}`);

  // Simulate processing: validate stock, charge payment, etc.
  await new Promise(r => setTimeout(r, 200));

  await pool.query(
    'UPDATE orders SET status=$1, processed_at=NOW() WHERE id=$2',
    ['completed', order.id]
  );

  console.log(`✅ Order ${order.id} completed`);
}

async function start() {
  let retries = 0;

  while (retries < MAX_RETRIES) {
    try {
      const conn = await amqp.connect(
        process.env.RABBITMQ_URL || 'amqp://shopflow:shopflow@rabbitmq:5672'
      );

      conn.on('error', err => {
        console.error('Connection error:', err.message);
        process.exit(1);
      });

      const channel = await conn.createChannel();
      await channel.assertQueue(QUEUE, { durable: true });
      channel.prefetch(5); // Process 5 messages at a time

      console.log(`🚀 Worker listening on queue: ${QUEUE}`);

      channel.consume(QUEUE, async (msg) => {
        if (!msg) return;
        try {
          const order = JSON.parse(msg.content.toString());
          await processOrder(order);
          channel.ack(msg);
        } catch (err) {
          console.error('Failed to process order:', err.message);
          // Requeue once, then discard to dead-letter
          channel.nack(msg, false, !msg.fields.redelivered);
        }
      });

      return; // Connected successfully
    } catch (err) {
      retries++;
      console.error(`Connection attempt ${retries} failed:`, err.message);
      await new Promise(r => setTimeout(r, 5000 * retries));
    }
  }

  console.error('Could not connect after retries. Exiting.');
  process.exit(1);
}

start();
