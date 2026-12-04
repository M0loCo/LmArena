CREATE TABLE idempotency_keys (
    idempotency_key text PRIMARY KEY,
    account_id    text NOT NULL,
    amount        bigint NOT NULL CHECK (amount > 0),
    charge_id     text NOT NULL UNIQUE,
    balance_after bigint NOT NULL CHECK (balance_after >= 0),
    created_at    timestamptz NOT NULL,
    expires_at    timestamptz NOT NULL
);

CREATE INDEX idempotency_keys_expiry_idx ON idempotency_keys (expires_at);

CREATE TABLE outbox (
    id         bigserial PRIMARY KEY,
    charge_id  text NOT NULL UNIQUE,
    account_id text NOT NULL,
    payload    jsonb NOT NULL,
    created_at timestamptz NOT NULL,
    sent_at    timestamptz
);

CREATE INDEX outbox_pending_idx ON outbox (id) WHERE sent_at IS NULL;
