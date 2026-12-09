# Arquitetura

## Visão geral

O TES é uma aplicação **Next.js full-stack**: o mesmo projeto serve as telas (React) e executa o backend (Server Actions e Route Handlers). Os arquivos ficam no S3 e seus metadados ficam em PostgreSQL no RDS, configurado via ambiente:

| Dado | Onde fica |
| --- | --- |
| Contas, senha, nome, descrição, chave da foto | **Cognito** (atributos do User Pool) |
| Imagens, áudio, vídeos e documentos | **S3** (bucket privado) |
| Metadados de mídia e campos do usuário | **PostgreSQL no RDS**, associados ao usuário e à chave do conteúdo |
| Versões e miniatura dos vídeos, e o estado do processamento | **S3** (`processed/`) e **PostgreSQL** (`video_processing`), gerados pelos workers |

```mermaid
flowchart TB
    subgraph Cliente
        UI[React: telas e componentes]
    end
    subgraph Next.js
        ACT[Server Actions]
        API[Route Handlers /api/*]
        CTRL[Controller de perfil]
        SVC[Service de perfil]
        REPO[Repository Cognito]
        MREPO[Repository PostgreSQL]
        LIB[lib/auth, lib/aws e lib/db]
    end
    UI --> ACT
    UI --> API
    ACT --> CTRL
    API --> CTRL
    CTRL --> SVC --> REPO
    REPO --> LIB
    SVC --> LIB
    API --> MREPO
    MREPO --> PG[(PostgreSQL / RDS)]
    LIB --> COG[(AWS Cognito)]
    LIB --> S3[(AWS S3)]
    UI -. PUT por URL pré-assinada .-> S3
```

## Camadas (MVC adaptado)

| Camada | Pasta | Responsabilidade |
| --- | --- | --- |
| View | `src/app`, `src/components` | Páginas, layouts e componentes. Sem regra de negócio. |
| Entrada | `src/app/actions`, `src/app/api` | Recebem a requisição e delegam. Server Actions servem as telas; Route Handlers servem a API REST. |
| Controller | `src/controllers` | Exige sessão verificada, valida a entrada com Zod e converte erros em `{ ok, status, error }`. |
| Service | `src/services` | Regras do perfil e da foto (dono do arquivo, limite de 5 MB, limpeza em caso de falha). Independente de HTTP. |
| Repository | `src/repositories` | Contratos e implementações de perfil (Cognito) e metadados (PostgreSQL). |
| Adaptadores | `src/lib/auth`, `src/lib/aws`, `src/lib/db` | Clientes Cognito, S3 e PostgreSQL, sessão, JWT e validação de mídia. |
| Models | `src/models` | Tipos e contratos compartilhados. |

Fluxo do perfil, que usa todas as camadas:

```text
Tela (Server Action) ─┐
API /api/profile ─────┴─> controller ─> service ─> repository ─> Cognito
            └────────────────────> S3 (foto)
```

Cadastro, login, logout e troca de senha ainda chamam os adaptadores de `src/lib/auth` diretamente a partir das Server Actions, sem controller. A galeria lista os objetos no S3 e consulta seus metadados no PostgreSQL por meio do repositório.

## Fluxos principais

### Cadastro e login

```mermaid
sequenceDiagram
    actor U as Usuário
    participant A as Server Action
    participant C as Cognito
    U->>A: signup (nome, username, e-mail, senha)
    A->>A: valida com Zod (inclui política de senha)
    A->>C: ListUsers (e-mail já existe?)
    A->>C: SignUp
    C-->>U: código por e-mail
    U->>A: /confirm-signup (username + código)
    A->>C: ConfirmSignUp
    U->>A: login (e-mail + senha)
    A->>C: InitiateAuth (USER_PASSWORD_AUTH)
    C-->>A: access token
    A-->>U: cookie HttpOnly com o token
```

### Sessão e autorização

- O **access token** do Cognito fica em um cookie `HttpOnly`, `SameSite=Lax` e `Secure` em produção, com a duração do token.
- A cada requisição protegida, o servidor verifica o JWT com `aws-jwt-verify` (emissor, expiração, User Pool, App Client e finalidade).
- A identidade do usuário é o `sub` do token. Todo acesso a dados confere se o recurso pertence a esse `sub`.
- Não há renovação automática: ao expirar, o usuário entra de novo.
- O layout do dashboard redireciona para `/login` quando não há sessão válida.

### Upload na galeria (direto ao S3)

```mermaid
sequenceDiagram
    participant B as Navegador
    participant N as Next.js
    participant S as S3
    B->>N: POST /api/s3/presign-put (nome, tipo, tamanho)
    N->>N: valida sessão, tipo e tamanho
    N-->>B: putUrl (5 min) + key
    B->>S: PUT arquivo na putUrl
    B->>N: GET /api/files
    N->>S: lista uploads/{userId}/
    N-->>B: arquivos com URL de visualização (1 h)
```

O arquivo nunca passa pelo servidor Next.js, o que dispensa limite de corpo de requisição e reduz a carga.

### Foto de perfil

1. `POST /api/s3/presign-put` com `scope: "avatar"` devolve `putUrl` e `key` em `avatars/{userId}/`.
2. O navegador envia a imagem ao S3.
3. `PUT /api/profile/avatar` com `{ key }`: o service confere o dono, o tipo e o limite de 5 MB, grava a chave em `custom:avatar_key` e apaga a foto anterior. Se algo falha, o arquivo enviado é removido.

### Processamento de vídeo (fila e workers)

1. O upload de um vídeo em `uploads/` gera um evento do S3, publicado na fila SQS `tes-video-jobs`.
2. Um worker do Auto Scaling Group de vídeo recebe a mensagem, baixa o original e gera as versões 720p e 480p e a miniatura com ffmpeg.
3. As saídas vão para `processed/{userId}/{uuid}/`, e o estado fica na tabela `video_processing`.
4. Depois de 3 falhas, a mensagem vai para a DLQ, que dispara um alarme. Os workers escalam pelo tamanho da fila, de 0 a 2.

Detalhes em [processamento-de-video.md](processamento-de-video.md).

## Layout dos dados no S3

```text
uploads/{userId}/{uuid}__{nome-sanitizado}   galeria
avatars/{userId}/...                          foto de perfil
processed/{userId}/{uuid}/                    versões e miniatura dos vídeos
```

O prefixo do usuário é verificado no servidor antes de assinar URLs ou excluir. Os metadados ficam na tabela PostgreSQL `file_metadata`, vinculados pelo par `(user_id, content_key)`; não são enviados ao S3. `filename`, `description` e `tags` são colunas editáveis; renomear não copia nem reescreve o objeto no S3. A implementação usa `DATABASE_URL` e `DATABASE_SSL_CA`, e o schema está em `infra/database/001_file_metadata.sql` e `infra/database/002_file_metadata_fields.sql`.

Metadados técnicos são extraídos no navegador durante o upload (MediaInfo em WebAssembly; EXIF para imagens) e enviados a `PUT /api/files/metadata?key=...`. O frontend pode consultar pelo mesmo endpoint ou receber `metadata` na listagem `GET /api/files`. Sem `DATABASE_URL`, as rotas de metadados respondem 503 e a galeria segue listando os arquivos sem eles. Campos indisponíveis ou não suportados pelo formato são omitidos. EXIF pode incluir localização GPS.

| Limite | Valor |
| --- | --- |
| Imagem | 50 MB |
| Vídeo | 500 MB |
| Documento | 100 MB (PDF, ZIP, TXT, DOC, DOCX) |
| Foto de perfil | 5 MB (JPEG, PNG, WebP, GIF) |

## Segurança

| Medida | Onde |
| --- | --- |
| Cookie HttpOnly, SameSite=Lax, Secure em produção | `src/lib/auth/session.ts` |
| JWT verificado no servidor; identidade = `sub` | `session.ts`, `authorization.ts` |
| Segredos só no servidor (sem `NEXT_PUBLIC_`) | `.env.example`, módulos com `server-only` |
| Bucket privado; acesso só por URL pré-assinada curta | `src/lib/aws/s3.ts` |
| Prefixo por usuário e bloqueio de `..` nas chaves | `assertPrefix` em `s3.ts` |
| Validação de entrada com Zod (mensagens em português) | `validation.ts`, `profile.controller.ts` |
| Política de senha replicada no cliente da aplicação | `cognitoPasswordSchema` |
| Credenciais AWS pela cadeia padrão do SDK (IAM Role na EC2); nenhuma chave no código | `src/lib/auth/client.ts` |
| Server Actions com verificação de origem padrão do Next.js | Next.js |
| HTTPS com certificado ACM e redirecionamento de HTTP | ALB |
| Entrada web das EC2 restrita ao Security Group do balanceador | Security Groups da aplicação |
| Regras gerenciadas e controle de volume por IP | WAF regional associado ao ALB |

## Infraestrutura

![Arquitetura AWS com ALB HTTPS, WAF e ACM, duas sub-redes públicas em zonas distintas, EC2 no Auto Scaling, RDS PostgreSQL em sub-redes privadas, métricas no CloudWatch e notificações por SNS](img/arquitetura-aws-rds.png)

O acesso à aplicação ocorre por `https://app.tes-projeto1.dynv6.net`, cujo DNS aponta para o ALB. O WAF filtra as requisições recebidas pelo balanceador; o ALB encaminha o tráfego HTTPS aos destinos saudáveis. Em cada EC2, o nginx repassa as requisições para o Next.js em `127.0.0.1:3000`.

Configuração implantada e validada em 07/12/2026:

| Peça | Configuração do ambiente |
| --- | --- |
| Região | `us-east-1` (Norte da Virgínia) |
| VPC | `tes-vpc`, com CIDR `10.0.0.0/16` |
| Sub-redes públicas | `10.0.1.0/24` em `us-east-1a` e `10.0.2.0/24` em `us-east-1b` |
| Rotas | As duas sub-redes usam `0.0.0.0/0` para o Internet Gateway |
| Sub-redes privadas (banco) | `10.0.3.0/24` em `us-east-1a` e `10.0.4.0/24` em `us-east-1b`, sem rota para o Internet Gateway |
| Rotas do banco | `tes-rtb-db-private`, somente com a rota local da VPC |
| Banco de dados | RDS PostgreSQL `tes-rds-postgres`, banco `tesapp`, `db.t4g.micro`, 20 GiB, Single-AZ, sem acesso público |
| Security Group do banco | `tes-sg-rds`, entrada TCP 5432 somente a partir do Security Group da EC2 |
| ALB | `tes-alb`, distribuído nas duas zonas; porta 80 redireciona para HTTPS/443 com certificado ACM |
| Security Groups | Entrada HTTPS das EC2 somente a partir do SG do ALB; novas EC2 usam SG próprio, sem entrada SSH |
| EC2 | Instância original adotada pelo ASG; nginx e `nextapp.service` iniciam a aplicação automaticamente |
| AMI e Launch Template | Imagem da aplicação preparada para iniciar novas EC2 `t3.small`, com IMDSv2 obrigatório, disco gp3 criptografado e monitoramento detalhado |
| Auto Scaling | `tes-app-asg`, com mínimo 1, desejado 1 e máximo 2; saúde ELB e warmup de 300 segundos |
| Políticas de escala | CPU ou memória acima de 80% em dois períodos de 60 segundos acionam a política de adicionar uma instância; redução de capacidade manual |
| Health check | HTTPS/443 em `/login`, resposta 200, intervalo de 30 segundos e limiar de dois sucessos/falhas nas transições |
| CloudWatch | CPU em `AWS/EC2`, RAM em `CWAgent` por instância e ASG, quatro alarmes do ALB e dois de utilização |
| SNS | Tópico de notificações com assinatura de e-mail confirmada; recebe alertas e recuperação dos alarmes |
| WAF | `tes-web-acl`, regional, em modo `block`: Common Rule Set, Known Bad Inputs e limite aproximado de 2.000 requisições por IP em 300 segundos |
| IAM | Perfil `ec2-app-role`, com permissões da aplicação para Cognito/S3 e `CloudWatchAgentServerPolicy` para o agente |
| Cognito | User Pool com os usuários e o perfil |
| S3 | Bucket privado `tes-app-es2`, com CORS permitindo a origem HTTPS do novo domínio |
| Endereço | <https://app.tes-projeto1.dynv6.net> |

O endereço antigo `32-194-55-125.sslip.io` apontava diretamente à EC2. A entrada web passou para o ALB; o IP público das instâncias é usado para conectividade de saída, enquanto os Security Groups restringem o acesso de entrada. O ASG mantém uma instância em operação normal e lança a segunda quando a política de escala é acionada.

O health check do ALB consulta a aplicação para decidir o encaminhamento de tráfego. O CloudWatch coleta métricas e aciona notificações e políticas de escala. O ASG também utiliza a saúde ELB para substituir instâncias sem saúde. A rota dedicada `/api/health` está implementada no código, responde sem autenticação e sem cache; os listeners públicos bloqueiam seu acesso. O target group registrado no estado Terraform ainda utiliza `/login`.

O agente é configurado pelo user data nas novas EC2. Quando precisa ser instalado, o script verifica a assinatura GPG do pacote e a chave esperada antes da instalação. A instância adotada recebeu a configuração do agente e o monitoramento detalhado separadamente. A imagem contém a versão da aplicação instalada na captura; atualizar o repositório não atualiza automaticamente a AMI ou as instâncias em execução.

### Banco de dados (RDS PostgreSQL)

O RDS guarda os metadados dos arquivos na tabela `file_metadata`; os arquivos em si continuam no S3. O banco fica em sub-redes privadas e só as EC2 da aplicação chegam a ele, pela rede da VPC.

| Item | Configuração |
| --- | --- |
| Rede | Duas sub-redes privadas em zonas distintas, reunidas no DB Subnet Group `tes-db-subnet-group`; a instância não tem acesso público |
| Instância | `tes-rds-postgres`, PostgreSQL 18, `db.t4g.micro`, 20 GiB, Single-AZ |
| Banco | `tesapp`, com a tabela `public.file_metadata`; o schema está em `infra/database/001_file_metadata.sql` e `infra/database/002_file_metadata_fields.sql`, aplicados nesta ordem |
| Acesso | `tes-sg-rds` aceita TCP 5432 somente do Security Group da EC2 |
| Conexão | A aplicação lê `DATABASE_URL` e valida o certificado do RDS com `DATABASE_SSL_CA`; a conexão usa TLS |

O caminho dos dados é: rota `/api/files/metadata` → `postgres-file-metadata.repository.ts` → RDS (porta 5432, TLS). A senha do banco e o certificado ficam apenas no ambiente do servidor, nunca no Git.

Validações do banco:

- Conexão da EC2 ao endpoint privado do RDS com `psql`, com TLS 1.3 confirmado.
- Migration `001_file_metadata.sql` aplicada e tabela `file_metadata` conferida (`user_id`, `content_key`, `metadata` JSONB e `updated_at`).
- Upload pela aplicação gravou o registro dos metadados, que continuou armazenado após reiniciar o serviço `nextapp`.

### Responsabilidade do Terraform

O módulo `infra/terraform` gerencia a rede, o ALB e seus listeners, os Security Groups, a captura opcional da AMI, o Launch Template, o ASG, as políticas de escala, os alarmes, o SNS e o WAF. O perfil IAM, o certificado ACM, os registros DNS, o Cognito e o bucket S3 são recursos existentes usados pela configuração. O CORS do bucket está em `infra/s3/cors.json` e foi aplicado separadamente. O RDS PostgreSQL, as sub-redes privadas, a tabela de rotas `tes-rtb-db-private` e o Security Group `tes-sg-rds` foram criados no console da AWS e ainda não são gerenciados pelo Terraform.

| Arquivo | Responsabilidade |
| --- | --- |
| `infra/terraform/main.tf` | VPC, sub-redes, rotas e SG original |
| `infra/terraform/alb.tf` | Balanceamento, HTTPS, regras de acesso e health check |
| `infra/terraform/ami.tf` e `autoscaling.tf` | Imagem, Launch Template, adoção da EC2, escala e recuperação |
| `infra/terraform/monitoring.tf` e `notifications.tf` | Alarmes do ALB e envio de notificações por SNS |
| `infra/terraform/waf.tf` | Web ACL e associação ao ALB |
| `infra/terraform/templates/autoscaling-user-data.sh.tftpl` | Inicialização do agente nas novas instâncias |
| `infra/autoscaling/cloudwatch-agent.json` | Coleta de memória com dimensão `AutoScalingGroupName` |

A EC2 original já foi adotada pelo ASG. Na adoção, o grupo foi criado vazio com processos suspensos; a EC2 foi anexada e validada; o attachment manual foi retirado do estado sem desregistrar o destino; `register_existing_instance` passou para `false`; as métricas por grupo foram preparadas; e o modo de adoção foi desativado. Essa transferência já está concluída e não precisa ser repetida. A proteção contra scale-in da original permite retirar a réplica ao reduzir a capacidade após os testes, preservando a possibilidade de substituição por falha de saúde.

O estado Terraform permanece local e deve ser preservado junto aos parâmetros do ambiente. As alterações usam esse mesmo estado e são aplicadas por um responsável de cada vez. O exemplo `terraform.tfvars.example` mantém os serviços opcionais desativados para configuração explícita; ele não substitui os valores locais do ambiente já implantado.

### Validações realizadas

Os testes na AWS foram realizados em 07/12/2026 com a imagem implantada naquele momento. As verificações locais abaixo foram executadas na branch integrada à `dev`.

| Validação | Resultado registrado |
| --- | --- |
| Terraform | Formatação e configuração aprovadas; 47 cenários simulados passaram, incluindo rede, ALB, ASG, adoção, SNS e WAF |
| Inicialização do agente | 6 testes passaram, com comandos de instalação e assinatura simulados |
| Aplicação | 132 testes passaram; lint e tipos aprovados |
| Build local | Turbopack falhou ao iniciar o subprocesso de processamento do CSS; build não aprovado nessa execução |
| Estresse de CPU | Pico próximo de 100%, escala de 1 para 2, nova EC2 saudável e notificação recebida por e-mail |
| Estresse de memória | Pico de 80,56%, CPU abaixo de 2%, escala de 1 para 2 e nova EC2 saudável |
| Carga HTTP em `/login` | 567 respostas 200, zero erros e p95 de 360 ms |
| Recuperação de EC2 parada | Instância temporária substituída; substituta observada saudável em cerca de 4 min 10 s. Das 192 sondagens, 189 retornaram 200, uma retornou 502 e duas tiveram timeout |
| Fluxos com duas EC2 | Login, navegação, envio/abertura de imagem e saída/nova entrada confirmados manualmente pela usuária |
| WAF | GET normal retornou 200; GET sem User-Agent passou em `count` e retornou 403 em `block`. Os fluxos funcionais continuaram funcionando após ativar os bloqueios |

As réplicas temporárias foram retiradas ao final dos testes, deixando capacidade desejada 1. O workflow de CI inclui as verificações da aplicação, os testes Terraform com AWS simulada e os testes de inicialização. Os scripts `infra/autoscaling/test_http_load.py` e `infra/waf/test_waf_probe.py` permitem repetir as sondagens externas separadamente da CI.

## Decisões de projeto

| Decisão | Motivo |
| --- | --- |
| PostgreSQL para metadados | Associa os dados técnicos da mídia ao usuário e ao objeto no S3; o Cognito continua responsável pelas contas e pelo perfil. |
| Upload direto ao S3 | Evita trafegar arquivos grandes pelo servidor. |
| Controller, service e repository no perfil | Isola regras de negócio de HTTP e de Cognito, e facilita testar sem AWS. |
| Next.js em modo `standalone` | Gera um servidor Node enxuto, simples de implantar na EC2 atrás de um proxy. |
| ALB como entrada web | Centraliza HTTPS e encaminha as requisições para os destinos saudáveis. |
| Auto Scaling com capacidade inicial 1 | Mantém uma instância normalmente e permite adicionar capacidade sob estresse. |
| WAF validado em `count` antes de `block` | Permite observar as regras e verificar os fluxos antes de aplicar bloqueios. |
| Estado do Terraform local | Mantém o mapeamento dos recursos já implantados, com aplicação das alterações por um responsável de cada vez. |
