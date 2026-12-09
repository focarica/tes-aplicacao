# TES — Galeria privada com AWS

Aplicação web em que cada usuário se cadastra, entra e guarda **fotos, vídeos e documentos privados**, com perfil editável. Projeto da disciplina *Tópicos em Engenharia de Software — Computação em Nuvem* (UFPI).

> **No ar:** <https://app.tes-projeto1.dynv6.net/>. A versão publicada ainda é anterior à API de perfil; veja as pendências em [docs/deploy-e-pendencias.md](docs/deploy-e-pendencias.md).

- **Autenticação:** AWS Cognito (cadastro com confirmação por e-mail, login, troca de senha).
- **Armazenamento:** bucket S3 privado; o navegador envia os arquivos direto ao S3 por URL pré-assinada.
- **Metadados:** nome, descrição, tags e dados técnicos de cada arquivo ficam em um PostgreSQL (RDS); o perfil vive nos atributos do Cognito.
- **Vídeos:** cada upload entra numa fila SQS; workers com ffmpeg geram versões em 720p e 480p e uma miniatura, e o usuário escolhe a qualidade no player.
- **Infraestrutura:** AWS em Terraform (VPC, ALB com WAF, Auto Scaling de EC2 para a aplicação e para os workers, RDS, SQS) e CI no GitHub Actions.

## Funcionalidades

| Área | O que faz |
| --- | --- |
| Conta | Cadastro (nome, username, e-mail, senha, descrição), confirmação por código, login por e-mail e senha, logout |
| Galeria | Upload direto ao S3, listagem por usuário, abas por tipo (imagem, vídeo, documento), busca por nome, tipo e formato, visualização em grade ou lista detalhada, prévia em modal, exclusão |
| Conteúdo | Renomear, descrever e adicionar tags aos arquivos; metadados extraídos no upload (dimensões, duração, codecs, EXIF) |
| Vídeo | Processamento assíncrono em 720p e 480p (só qualidades menores ou iguais à original), miniatura e seletor de qualidade na prévia, que mantém o ponto da reprodução ao trocar |
| Perfil | Ver e editar nome e descrição, trocar foto e senha (username e e-mail são somente leitura) |
| API REST | Perfil (`/api/profile`), arquivos, metadados (`/api/files/metadata`) e versões do vídeo (`/api/files/video`) — ver [docs/api.md](docs/api.md) |

## Arquitetura

### Na AWS

![Arquitetura AWS da aplicação: o usuário acessa por HTTPS o Application Load Balancer, protegido por WAF e certificado ACM, que distribui as requisições para EC2 em Auto Scaling nas sub-redes públicas da VPC tes-vpc; as EC2 usam a IAM Role ec2-app-role para acessar o Cognito e o S3 e se conectam ao RDS PostgreSQL nas sub-redes privadas; CloudWatch e SNS monitoram e avisam por e-mail](docs/img/arquitetura-aws-rds.png)

Região `us-east-1`. O acesso é por HTTPS em `app.tes-projeto1.dynv6.net`: o ALB, com certificado ACM e WAF, distribui as requisições para as EC2 (nginx + Next.js) do Auto Scaling, em duas sub-redes públicas da VPC `tes-vpc`. A IAM Role `ec2-app-role` dá à aplicação acesso ao Cognito e ao bucket S3 privado, sem chaves no código. Os metadados dos arquivos ficam em um RDS PostgreSQL privado, em sub-redes sem rota para a internet, acessível somente pelas EC2 na porta 5432, com TLS. CloudWatch e SNS monitoram CPU e memória e avisam por e-mail. Configuração completa em [docs/arquitetura.md](docs/arquitetura.md#infraestrutura).

### Na aplicação

```mermaid
flowchart LR
    B[Navegador] -->|Server Actions / API| N[Next.js]
    N --> C[Controller] --> S[Service] --> R[Repository] --> COG[(Cognito)]
    R --> PG[(PostgreSQL RDS)]
    N -->|URL pré-assinada| B
    B -->|PUT direto| S3[(S3 privado)]
    S --> S3
    S3 -->|evento do upload| Q[[Fila SQS]]
    Q --> W[Worker ffmpeg] -->|versões e miniatura| S3
    W --> PG
```

MVC adaptado ao Next.js, em camadas. Explicação completa em [docs/arquitetura.md](docs/arquitetura.md).

## Stack

Next.js 16 (App Router) · React 19 · TypeScript · Tailwind CSS v4 · AWS SDK v3 (Cognito, S3, SQS) · ffmpeg · PostgreSQL (RDS, via `pg`) · Zod · Vitest · Terraform · EC2 + nginx · GitHub Actions.
Detalhes e versões em [docs/stack.md](docs/stack.md).

## Como executar

Requisitos: **Node.js 22** (ver `.nvmrc`) e npm.

```bash
git clone https://github.com/focarica/tes-aplicacao.git
cd tes-aplicacao
npm ci
cp .env.example .env.local   # preencha com os dados do Cognito e do S3
npm run dev                  # http://localhost:3000
```

Cadastro, login e galeria precisam de um User Pool do Cognito e de um bucket S3 já criados. O passo a passo completo está em [docs/como-rodar-e-testar.md](docs/como-rodar-e-testar.md).

### Scripts

| Comando | Função |
| --- | --- |
| `npm run dev` | Servidor de desenvolvimento |
| `npm run build` / `npm start` | Build de produção (modo `standalone`) e execução |
| `npm test` | Testes automatizados (Vitest, sem chamadas reais à AWS) |
| `npm run typecheck` | Checagem de tipos (`tsc --noEmit`) |
| `npm run lint` | ESLint com zero avisos permitidos |

## Estrutura do repositório

```text
src/
  app/            Páginas, layouts, Server Actions e rotas de API
  components/     Componentes de interface (auth, galeria, perfil)
  controllers/    Sessão, validação (Zod) e tradução de erros em status HTTP
  services/       Regras de negócio (perfil, foto, vídeos, contrato de autenticação)
  repositories/   Acesso a dados (Cognito e PostgreSQL)
  models/         Tipos e contratos
  lib/auth/       Adaptadores Cognito, sessão (cookie + JWT) e validação
  lib/aws/        Adaptadores S3 (presign, listagem, exclusão) e armazenamento das versões de vídeo
  lib/db/         Conexão com o PostgreSQL
  lib/video/      Chaves de upload e biblioteca de vídeos da aplicação
  worker/         Worker de vídeo: consumo da fila SQS e ffmpeg
tests/            Testes unitários e de fluxo (Vitest)
infra/            Terraform (rede, Auto Scaling, banco, WAF) e guias de Cognito e S3
.github/          Pipeline de CI (testes, lint e build em PRs)
docs/             Documentação do projeto
```

## Frontend

O visual segue o projeto `gallery-TES`: Tailwind CSS v4, paleta em
`src/app/globals.css` (parchment, cream, sand, espresso e latte), cards
arredondados e layout responsivo. As telas de início, login, cadastro,
confirmação e dashboard usam o mesmo tema.

O dashboard exibe a galeria com abas por tipo, busca por nome, tipo e formato,
visualização em grade ou lista detalhada, estado vazio, upload, edição de nome,
descrição e tags, e exclusão. Na prévia de um vídeo já processado, o campo
"Qualidade" permite alternar entre o original, 720p e 480p sem perder o ponto
da reprodução. O envio usa URL pré-assinada e vai direto do navegador para o S3; a
listagem lê o prefixo do usuário autenticado e devolve URLs de visualização
assinadas. É preciso configurar o bucket e `S3_BUCKET` (ver `infra/README.md`).

O cabeçalho do dashboard mostra "Galeria" ou "Perfil" no canto superior esquerdo,
em Geist Mono e com animação a cada troca de rota, e a foto e o nome do usuário
no canto direito. Clicar no usuário abre um menu com "Editar perfil" e "Galeria".
O botão vermelho de sair fica no rodapé, também à direita. Cada navegação exibe
um overlay de tela cheia (montado no `body`) com fundo escuro, e as páginas e
menus entram com animação (respeitando `prefers-reduced-motion`). Imagens
aparecem de uma vez, sem desenho progressivo. O modal de prévia de mídia fica
centralizado na janela e anima na abertura e no fechamento. Em
`/dashboard/perfil` foto, dados e edição ficam no mesmo card; clicar na foto abre
o seletor de arquivo (com ícone de pincel no hover). O usuário vê nome, username,
email, foto, descrição e data de criação, edita nome e descrição e altera a
senha. Username e email são somente leitura nesta versão.

Limites de upload: 50 MB por imagem, 500 MB por vídeo e 100 MB por documento.

## Backend de perfil: o que foi feito e como foi integrado

O backend de perfil implementa as camadas previstas na organização acima, sem
banco de dados novo: o perfil continua nos atributos do Cognito e a foto no S3.

```text
Telas (Server Actions) ─┐
API /api/profile ───────┴─> controller ─> serviço ─> repositório ─> Cognito
                                             └──────────────────────> S3 (foto)
```

**O que foi feito**

- `src/repositories/cognito-user.repository.ts`: lê e grava o perfil no Cognito
  e recusa acessar o perfil de outro usuário.
- `src/services/user.service.ts`: regras do perfil e da foto (dono do arquivo,
  imagem de até 5 MB, remoção do envio quando algo falha e da foto anterior). O
  perfil devolvido não inclui a chave interna da foto.
- `src/controllers/profile.controller.ts`: exige sessão verificada, valida a
  entrada com Zod, com mensagens em português, e traduz erros em status HTTP.
- `src/app/api/profile`: API REST de perfil (ver [docs/api.md](docs/api.md)).
- 75 testes automatizados novos, sem chamadas à AWS.

## Documentação

| Documento | Conteúdo |
| --- | --- |
| [docs/stack.md](docs/stack.md) | Tecnologias, versões e o papel de cada uma |
| [docs/arquitetura.md](docs/arquitetura.md) | Camadas, fluxos (login, upload, perfil), segurança, infraestrutura na AWS e decisões |
| [docs/api.md](docs/api.md) | Rotas HTTP, formatos e códigos de erro |
| [docs/como-rodar-e-testar.md](docs/como-rodar-e-testar.md) | Configuração, variáveis, execução, testes, build |
| [docs/processamento-de-video.md](docs/processamento-de-video.md) | Fila SQS e workers que geram as versões e a miniatura dos vídeos |
| [infra/README.md](infra/README.md) | Terraform da rede, Security Group, IAM e S3 |
| [infra/cognito/README.md](infra/cognito/README.md) | Configuração do User Pool e App Client |
| [docs/deploy-e-pendencias.md](docs/deploy-e-pendencias.md) | Estado da publicação, como publicar uma nova versão, pendências, limitações e problemas conhecidos |

## Convenções

- Código e mensagens ao usuário em português; commits no padrão *Conventional Commits* (`feat:`, `fix:`, `docs:`, `refactor:`).
- Segredos ficam só no servidor (`.env.local`, nunca com prefixo `NEXT_PUBLIC_`) e não vão para o Git.
- Este projeto usa uma versão do Next.js com mudanças incompatíveis; consulte `AGENTS.md` e `node_modules/next/dist/docs/` antes de alterar convenções do framework.
