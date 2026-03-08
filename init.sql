-- ShopFlow database schema
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

CREATE TABLE IF NOT EXISTS products (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name        VARCHAR(255) NOT NULL,
    description TEXT,
    price       NUMERIC(10,2) NOT NULL,
    stock       INTEGER NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS orders (
    id           UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    product_id   UUID REFERENCES products(id),
    user_id      UUID NOT NULL,
    quantity     INTEGER NOT NULL,
    status       VARCHAR(50) NOT NULL DEFAULT 'pending',
    created_at   TIMESTAMPTZ DEFAULT NOW(),
    processed_at TIMESTAMPTZ
);

CREATE INDEX idx_orders_status    ON orders(status);
CREATE INDEX idx_orders_user_id   ON orders(user_id);
CREATE INDEX idx_products_created ON products(created_at DESC);

-- Seed data
INSERT INTO products (name, description, price, stock) VALUES
    ('Laptop Pro 15"',    'High-performance laptop',      1299.99, 50),
    ('Wireless Mouse',    'Ergonomic wireless mouse',       29.99, 200),
    ('Mechanical Keyboard','RGB mechanical keyboard',       89.99, 150),
    ('USB-C Hub',         '7-in-1 USB-C hub',              49.99, 100),
    ('Monitor 27"',       '4K IPS display',               499.99,  30);
