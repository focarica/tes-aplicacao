ALTER TABLE file_metadata
  ADD COLUMN IF NOT EXISTS filename text,
  ADD COLUMN IF NOT EXISTS description text,
  ADD COLUMN IF NOT EXISTS tags text[];

-- Copia (sem apagar) descrição/tags que versões anteriores guardavam no JSONB.
UPDATE file_metadata
SET description = metadata->>'description'
WHERE description IS NULL AND jsonb_typeof(metadata->'description') = 'string';

UPDATE file_metadata
SET tags = ARRAY(SELECT jsonb_array_elements_text(metadata->'tags'))
WHERE tags IS NULL AND jsonb_typeof(metadata->'tags') = 'array';
