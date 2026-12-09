# TES — Sistema de Gerenciamento Multimídia na AWS

Aplicação web para armazenar, organizar, pesquisar e reproduzir imagens, áudios e vídeos privados por usuário.

O projeto integra desenvolvimento full-stack, persistência de dados e infraestrutura em nuvem. Foi desenvolvido para a disciplina **Tópicos em Engenharia de Software — Computação em Nuvem**, da UFPI.

**Aplicação:** https://app.tes-projeto1.dynv6.net

## Visão geral

Cada usuário possui uma galeria privada, acessível após autenticação.

Os arquivos ficam em um bucket privado do Amazon S3. Seus nomes, descrições, tags e metadados técnicos são persistidos no Amazon RDS PostgreSQL.

A autenticação e os dados do perfil são gerenciados pelo Amazon Cognito. O acesso à aplicação ocorre por HTTPS através de um Application Load Balancer, protegido pelo AWS WAF.

A aplicação web é executada em EC2 com nginx e Next.js. O Auto Scaling permite adicionar capacidade conforme a utilização dos servidores.

## Funcionalidades

| Área | Recursos |
| --- | --- |
| Conta | Cadastro, confirmação por e-mail, login e logout |
| Perfil | Consulta e edição de nome, descrição, foto e senha |
| Upload | Envio de imagens, áudios, vídeos e documentos |
| Galeria | Visualização em grade ou lista, com filtros por tipo |
| Pesquisa | Busca por nome, descrição e tags |
| Edição | Alteração das informações dos arquivos |
| Visualização | Prévia de imagens e reprodução de áudio e vídeo |
| Metadados | Extração e persistência de informações técnicas |
| Download | Acesso aos arquivos por URLs temporárias |
| Exclusão | Remoção dos arquivos e dos metadados associados |

A aplicação verifica a identidade do usuário e a propriedade dos objetos antes de permitir acesso ou alterações.

Os vídeos são reproduzidos na qualidade do arquivo original enviado.

## Como os arquivos são tratados

1. O usuário entra na aplicação pelo Cognito.
2. A aplicação prepara uma URL pré-assinada para o upload.
3. O navegador envia o arquivo diretamente ao S3.
4. Os metadados extraídos são enviados à API.
5. As informações são persistidas no PostgreSQL.
6. A galeria associa os arquivos aos seus metadados.
7. A visualização e o download utilizam URLs temporárias de leitura.

Ao editar nome, descrição ou tags, as informações são atualizadas no banco. A chave do objeto no S3 permanece estável.

## Arquitetura AWS

![Arquitetura da aplicação na AWS](docs/img/arquitetura-aws-rds.png)

| Serviço | Responsabilidade |
| --- | --- |
| Amazon Cognito | Autenticação e dados do perfil |
| Amazon S3 | Armazenamento privado dos arquivos |
| Amazon RDS PostgreSQL | Persistência dos metadados |
| Amazon EC2 | Execução da aplicação Next.js com nginx |
| Application Load Balancer | Entrada HTTPS e distribuição das requisições |
| AWS Certificate Manager | Certificado HTTPS utilizado pelo ALB |
| EC2 Auto Scaling | Escala e recuperação das instâncias |
| Amazon CloudWatch | Métricas e alarmes |
| Amazon SNS | Notificações dos alarmes |
| AWS WAF | Filtragem das requisições recebidas pelo ALB |

A infraestrutura utiliza a região `us-east-1`.

### Rede, aplicação e balanceamento

A VPC possui duas sub-redes públicas, em zonas de disponibilidade distintas, para o ALB e as instâncias da aplicação, além de duas sub-redes privadas destinadas ao RDS.

O ALB encaminha as requisições aos destinos saudáveis. As instâncias executam nginx e Next.js, e sua entrada web aceita tráfego proveniente do Security Group do ALB.

O Auto Scaling utiliza uma AMI da aplicação e um Launch Template. As políticas de escala consideram a utilização de CPU ou memória acima de 80%.

O health check consulta a rota `/api/health` para verificar a disponibilidade da aplicação.

### Persistência

O RDS fica nas sub-redes privadas, sem acesso direto à internet, com conexões autorizadas pelos Security Groups na porta 5432 e protegidas por TLS.

Os arquivos permanecem no S3. O banco mantém os dados associados aos objetos, identificados pelo usuário e pela chave do conteúdo.

### Monitoramento

O CloudWatch acompanha métricas dos serviços e das instâncias. A utilização de memória é coletada pelo CloudWatch Agent.

Os alarmes acompanham utilização de recursos, saúde dos destinos e erros HTTP. As notificações são encaminhadas por SNS para o e-mail configurado.

### Provisionamento

O Terraform gerencia os recursos declarados em `infra/terraform`, incluindo a rede pública, balanceamento, escala, monitoramento e WAF.

O RDS e sua rede privada foram provisionados pelo console e estão documentados separadamente.

Consulte [Arquitetura](docs/arquitetura.md) e [Infraestrutura](infra/README.md).

## Tecnologias

| Camada | Tecnologias |
| --- | --- |
| Aplicação | Next.js 16, React 19 e TypeScript |
| Interface | Tailwind CSS |
| Validação | Zod |
| Integração AWS | AWS SDK para JavaScript |
| Persistência | PostgreSQL com `pg` |
| Metadados | MediaInfo e EXIF |
| Testes | Vitest |
| Qualidade | ESLint e TypeScript |
| Infraestrutura | Terraform |
| Integração contínua | GitHub Actions |

## Executar em desenvolvimento

### Pré-requisitos

- Node.js 22 e npm.
- Cognito e bucket S3 configurados.
- Credenciais temporárias ou perfil AWS para desenvolvimento.
- Conexão PostgreSQL com TLS para as operações de metadados.
- Variáveis de ambiente preenchidas conforme `.env.example`.

### Instalação

```bash
git clone --branch dev https://github.com/focarica/tes-aplicacao.git
cd tes-aplicacao
npm ci --include=dev
cp .env.example .env.local
```

Preencha `.env.local` antes de iniciar a aplicação.

| Configuração | Finalidade |
| --- | --- |
| `AWS_REGION` | Região dos serviços AWS |
| `COGNITO_USER_POOL_ID` | User Pool utilizado na autenticação |
| `COGNITO_CLIENT_ID` | App Client do Cognito |
| `COGNITO_CLIENT_SECRET` | Segredo do App Client, quando aplicável |
| `S3_BUCKET` | Bucket dos arquivos |
| `DATABASE_URL` | Conexão PostgreSQL |
| `DATABASE_SSL_CA` | Certificado CA fornecido ao cliente PostgreSQL, quando utilizado |

O acesso ao RDS privado exige conectividade pela rede autorizada. A configuração de TLS está descrita na documentação de infraestrutura.

Aplique as migrations de `infra/database` na ordem numérica antes de utilizar as funcionalidades que dependem do banco.

### Iniciar a aplicação

```bash
npm run dev
```

Acesse http://localhost:3000.

O passo a passo completo está em [Como executar e testar](docs/como-rodar-e-testar.md).

## Comandos disponíveis

| Comando | Finalidade |
| --- | --- |
| `npm run dev` | Iniciar o ambiente de desenvolvimento |
| `npm run build` | Gerar o build de produção |
| `npm test` | Executar os testes automatizados |
| `npm run lint` | Verificar o código com ESLint |
| `npm run typecheck` | Verificar os tipos TypeScript |

## Build e execução em produção

O projeto utiliza a saída `standalone` do Next.js:

```bash
npm ci --include=dev
npm run build
cp -r public .next/standalone/
cp -r .next/static .next/standalone/.next/
node .next/standalone/server.js
```

Na AWS, a aplicação é executada como serviço atrás do nginx e do ALB.

As atualizações preservam a configuração do ambiente e devem aplicar as migrations necessárias antes da troca da versão publicada.

A AMI e o Launch Template devem acompanhar o deploy para que novas instâncias recebam a mesma versão.

O GitHub Actions executa a integração contínua. A publicação no ambiente AWS ocorre em uma etapa operacional separada.

## Testes e integração contínua

A CI verifica:

- Testes automatizados da aplicação.
- ESLint.
- Tipos TypeScript.
- Build de produção.
- Formatação e validação do Terraform.
- Cenários de infraestrutura com AWS simulada.
- Inicialização do CloudWatch Agent com dependências simuladas.

As validações no ambiente AWS incluem:

- Login e consulta do perfil.
- Upload e download de arquivos.
- Edição e persistência dos metadados.
- Exclusão dos arquivos e dos registros associados.
- Escala por CPU e memória.
- Funcionamento com duas EC2.
- Recuperação de instâncias.
- Envio de notificações por e-mail.

[Consultar execuções da CI](https://github.com/focarica/tes-aplicacao/actions/workflows/ci.yml).

## Segurança

- Autenticação com Cognito e verificação dos tokens no servidor.
- Sessão em cookie `HttpOnly`, com `Secure` em produção.
- Verificação do proprietário dos objetos.
- Bucket privado e URLs pré-assinadas com validade temporária.
- Uso de IAM Role nas EC2.
- Banco privado com conexão TLS.
- Entrada web das EC2 restrita ao ALB.
- HTTPS com ACM.
- WAF aplicado às requisições recebidas pelo balanceador.
- Segredos mantidos no ambiente do servidor e fora do Git.

## Estrutura principal

```text
src/
  app/            Páginas, Server Actions e APIs
  components/     Componentes da interface
  controllers/    Validação e tratamento das requisições
  services/       Regras de negócio
  repositories/   Persistência e acesso aos dados
  models/         Tipos e contratos
  lib/            Integrações e utilitários

tests/            Testes automatizados
infra/            Terraform, migrations e configurações AWS
docs/             Documentação técnica
.github/          Workflows de integração contínua
```

## Documentação

| Documento | Conteúdo |
| --- | --- |
| [Arquitetura](docs/arquitetura.md) | Componentes, fluxos e decisões |
| [Infraestrutura](infra/README.md) | Terraform, rede, serviços AWS e RDS |
| [API](docs/api.md) | Rotas, formatos e respostas |
| [Execução e testes](docs/como-rodar-e-testar.md) | Configuração e verificações |
| [Stack](docs/stack.md) | Tecnologias utilizadas |

## Desenvolvimento e colaboração

- Desenvolver alterações em branches associadas às tarefas.
- Utilizar mensagens de commit no padrão Conventional Commits.
- Submeter alterações por pull request para revisão.
- Executar as verificações pertinentes antes da integração.
- Manter credenciais, estados Terraform e arquivos de ambiente fora do Git.
- Consultar `AGENTS.md` antes de alterar o projeto.
