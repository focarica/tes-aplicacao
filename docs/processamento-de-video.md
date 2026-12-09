# Processamento de vídeo (fila e workers)

Os vídeos enviados à galeria são processados em segundo plano. Cada upload vira uma mensagem numa fila SQS. Workers com ffmpeg, num Auto Scaling Group próprio, geram versões em qualidades menores e uma miniatura, sem ocupar os servidores web.

```text
Navegador ──PUT (URL pré-assinada)──> S3: uploads/{userId}/{uuid}__video.mp4
                                        │ evento ObjectCreated (Put, CompleteMultipartUpload)
                                        ▼
                              SQS tes-video-jobs ──(3 falhas)──> SQS tes-video-jobs-dlq ──> alarme SNS
                                        │ long polling
                                        ▼
                  ASG de workers (EC2 + ffmpeg), de 0 a 2, escalado pela fila
                    1. baixa o original            3. envia para processed/{userId}/{uuid}/
                    2. gera 720p, 480p e miniatura 4. registra o estado no PostgreSQL
```

## Por que fila e workers

- **O upload termina na hora.** A conversão é pesada (CPU e minutos por vídeo) e acontece depois, sem prender a requisição nem o servidor web.
- **Escala independente.** Os servidores web escalam por CPU e RAM. Os workers escalam pelo tamanho da fila e voltam a zero quando ela fica vazia.
- **Nada se perde.** Se um worker falha ou é desligado no meio de uma conversão, a mensagem volta à fila. Depois de 3 tentativas, ela vai para a DLQ, que dispara um alarme.

## Saídas

| Arquivo | Conteúdo |
| --- | --- |
| `processed/{userId}/{uuid}/720p.mp4` | Versão 720p (H.264 + AAC, `faststart` para começar a tocar antes do fim do download) |
| `processed/{userId}/{uuid}/480p.mp4` | Versão 480p |
| `processed/{userId}/{uuid}/thumb.jpg` | Miniatura com 480 px de largura, tirada no primeiro segundo |

- Só são geradas qualidades **menores ou iguais à original**: um vídeo 480p não ganha versão 720p.
- A altura vale para o **lado menor**, então vídeos em pé também funcionam.
- A rotação gravada pelo celular é considerada.
- As qualidades vêm de `VIDEO_RENDITIONS` (padrão `720,480`).
- O `{uuid}` é o mesmo da chave original e não muda quando o arquivo é renomeado.

## Estado no banco

A tabela `video_processing` (`infra/database/003_video_processing.sql`) guarda o estado de cada vídeo:

| Estado | Significado |
| --- | --- |
| `processing` | Um worker está convertendo o vídeo; `attempts` conta as tentativas |
| `done` | Versões e miniatura prontas; `renditions` lista as versões e `thumbnail_key`, a miniatura |
| `failed` | A última tentativa falhou; `error` guarda o motivo |

A tabela é separada de `file_metadata` para não sobrescrever os metadados extraídos no navegador.

**Idempotência.** O SQS pode entregar a mesma mensagem mais de uma vez. O worker não reabre um vídeo `done`, e os arquivos de saída têm nomes fixos.

## Falhas

| Situação | O que acontece |
| --- | --- |
| Arquivo apagado antes de ser processado | A mensagem é descartada sem erro |
| Arquivo que não é vídeo, ou evento de teste do S3 | Ignorado; a mensagem é apagada |
| Arquivo marcado como vídeo, mas sem faixa de vídeo | Registrado como `failed`, sem repetir |
| Erro do ffmpeg, do S3 ou do banco | Registrado como `failed`; a mensagem volta à fila e, depois de 3 tentativas, vai para a DLQ |
| Falha só na miniatura | As versões são mantidas e a miniatura fica em branco |

## Na aplicação

- `GET /api/files/video?key=<chave>` informa o estado e devolve links assinados das versões e da miniatura (formato em [api.md](api.md)). O serviço `src/services/video-library.service.ts` só assina chaves da pasta do próprio vídeo.
- Ao excluir o vídeo (`DELETE /api/files`), as versões, a miniatura e o estado também são apagados. Uma falha nessa limpeza fica no log sem desfazer a exclusão.
- A `ec2-app-role` precisa de `s3:GetObject` e `s3:DeleteObject` em `processed/*`.
- O modal de prévia (`src/components/FilePreviewModal.tsx`) consulta essa rota e mostra o seletor "Qualidade" (Original, 720p, 480p) quando o vídeo já foi processado; ao trocar, o vídeo continua do mesmo ponto.

## Código

| Arquivo | Papel |
| --- | --- |
| `src/worker/main.ts` | Ponto de entrada: valida o ambiente e roda pela fila ou por uma única chave |
| `src/worker/queue-consumer.ts` | Long polling, renovação da visibilidade a cada 5 minutos e encerramento seguro |
| `src/worker/messages.ts` | Lê a notificação do S3 e extrai dono e UUID da chave |
| `src/worker/ffmpeg.ts` | ffprobe, plano de qualidades, argumentos do ffmpeg e miniatura |
| `src/services/video-processing.service.ts` | Orquestra baixar, converter, enviar e registrar |
| `src/services/video-library.service.ts` | Consulta da aplicação: estado, links das versões e remoção |
| `src/app/api/files/video/route.ts` | Rota com o estado e as versões |
| `src/repositories/postgres-video-processing.repository.ts` | Estado no PostgreSQL |
| `src/lib/aws/video-storage.ts` | Operações no S3 (cabeçalho, download e envio por stream, exclusão por prefixo) |

## Executar localmente

Requisitos: ffmpeg com o codificador `libx264` (o ffmpeg do Ubuntu tem; algumas builds "free" não), credenciais AWS locais e as variáveis da aplicação.

```bash
npm run worker:build                              # gera dist/worker.cjs com esbuild
npm run worker:once -- uploads/{userId}/{uuid}__video.mp4   # processa um vídeo, sem fila
VIDEO_QUEUE_URL=https://sqs... npm run worker     # consome a fila até Ctrl+C
```

| Variável | Uso |
| --- | --- |
| `AWS_REGION`, `S3_BUCKET`, `DATABASE_URL`, `DATABASE_SSL_CA` | As mesmas da aplicação |
| `VIDEO_QUEUE_URL` | Fila SQS (saída `video_queue_url` do Terraform) |
| `VIDEO_RENDITIONS` | Qualidades, padrão `720,480` |
| `VIDEO_WORK_DIR` | Pasta temporária, padrão `/tmp/tes-video` |
| `FFMPEG_PATH`, `FFPROBE_PATH` | Caminhos, se o ffmpeg não estiver no `PATH` |

O worker roda com `node --conditions=react-server`, para que o pacote `server-only` dos módulos de banco funcione fora do Next. Os scripts `npm run worker` e `worker:once` já passam a flag.

## Infraestrutura

Tudo fica em `infra/terraform/video_*.tf`, atrás de `enable_video_processing` (desligado por padrão). Variáveis, IAM e passos de ativação estão em [infra/README.md](../infra/README.md#processamento-de-vídeo).

| Recurso | Configuração |
| --- | --- |
| SQS `tes-video-jobs` | Visibilidade de 30 minutos, long polling de 20 segundos, retenção de 4 dias, criptografia gerenciada |
| SQS `tes-video-jobs-dlq` | Recebe a mensagem depois de 3 tentativas; guarda por 14 dias |
| Notificação do S3 | Uploads novos em `uploads/` publicam na fila; a política só aceita o bucket da galeria |
| IAM Role dos workers | Consumir a fila, ler `uploads/*`, gravar `processed/*` e ler o parâmetro da `DATABASE_URL` no SSM |
| Security Group | Sem entrada; saída para SQS, S3, SSM, RDS e pacotes |
| Auto Scaling | De 0 a 2 workers. Vídeo na fila adiciona um; 15 minutos sem fila e sem processamento remove um |
| Alarme da DLQ | Avisa pelo tópico SNS da equipe |

## Custos e limites

- Com a fila vazia, não há nenhuma EC2 de worker ligada.
- O `t3.small` converte devagar; `video_worker_instance_type` aceita `t3.medium` ou `c5.large`.
- Um worker processa um vídeo por vez, com `-preset veryfast` para reduzir o tempo de CPU.
- Ao reduzir a escala, um worker desligado no meio de uma conversão devolve o vídeo à fila, que é processado de novo por outro worker.
