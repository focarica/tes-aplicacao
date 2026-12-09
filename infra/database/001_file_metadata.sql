CREATE TABLE IF NOT EXISTS file_metadata (
  user_id text NOT NULL,
  content_key text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, content_key)
);
