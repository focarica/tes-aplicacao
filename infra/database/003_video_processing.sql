-- Estado do processamento assíncrono de vídeos (fila SQS + workers).
-- content_id é o UUID da chave uploads/{userId}/{uuid}__{nome}: não muda ao renomear o arquivo.
CREATE TABLE IF NOT EXISTS video_processing (
  user_id       text        NOT NULL,
  content_id    text        NOT NULL,
  source_key    text        NOT NULL,
  status        text        NOT NULL CHECK (status IN ('pending', 'processing', 'done', 'failed')),
  attempts      integer     NOT NULL DEFAULT 0,
  error         text,
  renditions    jsonb       NOT NULL DEFAULT '[]'::jsonb,
  thumbnail_key text,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, content_id)
);
