CREATE TABLE cafe_subscriptions (
  cafe_id INTEGER PRIMARY KEY REFERENCES cafes(id),
  started_at TEXT NOT NULL,
  renews_at TEXT NOT NULL CHECK (renews_at > started_at)
);
