# API HTTP

Todas as rotas exigem login (cookie de sessão `tes_access_token`) e respondem JSON. Sem sessão válida, devolvem **401**.

## Perfil

Respondem `{ "profile": ... }` ou `{ "error": "mensagem" }`. O perfil não inclui a chave interna da foto.

| Método | Rota | Corpo (JSON) | Sucesso |
| --- | --- | --- | --- |
| `GET` | `/api/profile` | — | 200 `{ profile }` |
| `PATCH` | `/api/profile` | `{ fullName, description }` | 200 `{ profile }` |
| `PUT` | `/api/profile/avatar` | `{ key }` | 200 `{ profile }` |

Formato de `profile`:

```json
{
  "id": "sub-do-cognito",
  "fullName": "Ana Silva",
  "username": "ana",
  "email": "ana@example.com",
  "profileImageUrl": "https://...assinada...",
  "description": "Fotógrafa",
  "createdAt": "2026-11-16T12:00:00.000Z"
}
```

| Status | Quando |
| --- | --- |
| 400 | Dados inválidos |
| 401 | Sem sessão |
| 403 | Foto de outro usuário |
| 404 | Foto ou perfil não encontrado |
| 415 | Falta `Content-Type: application/json` |
| 500 | Falha de configuração ou da AWS |

## Upload (galeria e foto de perfil)

### `POST /api/s3/presign-put`

Corpo:

```json
{ "filename": "foto.png", "contentType": "image/png", "size": 123456, "scope": "gallery" }
```

`scope` é `"gallery"` (padrão) ou `"avatar"`. Resposta: `{ "putUrl": "...", "key": "..." }`. A URL vale **5 minutos**. Erros: 400 (tipo ou tamanho não permitido), 401, 500.

Troca de foto pela API, em 3 passos:

1. `POST /api/s3/presign-put` com `scope: "avatar"`.
2. `PUT putUrl` com o arquivo, direto no S3 (com o mesmo `Content-Type`).
3. `PUT /api/profile/avatar` com `{ key }`: valida a imagem (até 5 MB), grava a chave e apaga a foto anterior.

## Arquivos da galeria

| Método | Rota | Descrição |
| --- | --- | --- |
| `GET` | `/api/files` | Lista os arquivos do usuário: `{ files: FileRecord[] }`, cada um com `viewUrl` assinada por 1 hora |
| `PATCH` | `/api/files?key=<chave>` | Edita `filename`, `description` e `tags`: `{ ok: true, key }` |
| `DELETE` | `/api/files?key=<chave>` | Exclui um arquivo do próprio usuário: `{ ok: true }` |
| `GET` | `/api/files/metadata?key=<chave>` | Consulta metadados técnicos e definidos pelo usuário: `{ metadata }` |
| `PUT` | `/api/files/metadata?key=<chave>` | Salva metadados extraídos e campos `description` e `tags`: `{ ok: true }` |
| `GET` | `/api/files/video?key=<chave>` | Estado do processamento e links das versões e da miniatura de um vídeo (ver abaixo) |

`GET /api/files` também inclui os metadados em cada `FileRecord`. As rotas exigem que a chave pertença ao usuário autenticado e que o arquivo exista no S3. Os campos editáveis (`filename`, `description`, `tags`) ficam em colunas da tabela `file_metadata`; os metadados técnicos ficam em `metadata` (JSONB). Renomear não altera a chave no S3. `PUT` aceita até 200 KB. Sem `DATABASE_URL`, a listagem continua disponível sem metadados e as rotas de edição respondem 503.

Exemplo de `metadata`:

```json
{
  "image": { "width": 1920, "height": 1080, "bitDepth": 24, "resolution": "300 x 300", "exif": {} },
  "video": { "durationSeconds": 42, "width": 1920, "height": 1080, "frameRate": 30, "videoCodec": "AVC", "audioCodec": "AAC", "bitrate": 4000000, "thumbnailKey": "uploads/..." },
  "audio": { "durationSeconds": 180, "bitrate": 320000, "sampleRate": 44100, "channels": 2, "codec": "MPEG Audio" }
}
```

Erros: 400 (chave ou metadados inválidos), 401, 403 (arquivo de outro usuário), 404 (arquivo não encontrado), 500 (falha do S3/PostgreSQL), 503 (RDS não configurado).

No upload de imagem, áudio ou vídeo, o navegador extrai os campos disponíveis com MediaInfo WASM e, para imagens, EXIF. O WASM é copiado para `public/MediaInfoModule.wasm` pelos scripts `dev` e `build`. Configure `DATABASE_URL` e, se necessário, `DATABASE_SSL_CA` com o certificado CA do RDS; aplique antes as migrations `infra/database/001_file_metadata.sql` e `infra/database/002_file_metadata_fields.sql`.

### Versões do vídeo: `GET /api/files/video?key=<chave>`

Os vídeos enviados são convertidos em segundo plano pelos workers (ver [processamento-de-video.md](processamento-de-video.md)). Esta rota informa o andamento e, quando o vídeo está pronto, devolve links assinados por 1 hora:

```json
{
  "status": "done",
  "renditions": [
    { "quality": "720p", "width": 1280, "height": 720, "url": "https://...assinada..." },
    { "quality": "480p", "width": 854, "height": 480, "url": "https://...assinada..." }
  ],
  "thumbnailUrl": "https://...assinada..."
}
```

| `status` | Significado |
| --- | --- |
| `pending` | O vídeo ainda não foi pego por um worker (ou não é um vídeo) |
| `processing` | Em conversão; `renditions` vem vazio |
| `done` | Versões e miniatura prontas |
| `failed` | A última tentativa falhou; os workers tentam até 3 vezes |

Só são listadas as qualidades menores ou iguais à original. Erros: 400 (chave sem o UUID do upload), 401, 403 (vídeo de outro usuário), 404 (original não encontrado), 500 e 503 (RDS não configurado). Ao excluir o vídeo com `DELETE /api/files`, as versões, a miniatura e o estado também são apagados.

## Limites de upload

| Tipo | Máximo | Formatos |
| --- | --- | --- |
| Imagem | 50 MB | `image/*` |
| Vídeo | 500 MB | `video/*` |
| Documento | 100 MB | PDF, ZIP, TXT, DOC, DOCX |
| Foto de perfil | 5 MB | JPEG, PNG, WebP, GIF |

## Autenticação, cadastro e senha

Cadastro, confirmação, login, logout e troca de senha **não são rotas REST**: são Server Actions (`src/app/actions/`) chamadas pelos formulários.
