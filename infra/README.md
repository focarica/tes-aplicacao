# Infraestrutura AWS

Terraform para gerenciar a rede, ALB HTTPS, captura opcional de AMI, Launch
Template, Auto Scaling, alarmes CloudWatch, notificações SNS e WAF. A aplicação
já está em execução atrás do ALB, com a EC2 original adotada pelo ASG.
A arquitetura, o diagrama e os resultados dos testes estão em
[docs/arquitetura.md](../docs/arquitetura.md#infraestrutura).
O RDS PostgreSQL e a rede privada do banco foram criados no console e não fazem parte do módulo;
veja [Banco de dados (RDS PostgreSQL)](#banco-de-dados-rds-postgresql).

## Configuração

Requisito: Terraform >= 1.7 e < 2.0. Os arquivos ficam em `infra/terraform`.

- `main.tf`: provedor AWS, rede e grupo de segurança.
- `alb.tf`: balanceamento, HTTPS, regras de acesso e health check.
- `ami.tf` e `autoscaling.tf`: imagem, Launch Template, ASG e escala por CPU/RAM.
- `monitoring.tf` e `notifications.tf`: alarmes do ALB e envio por SNS.
- `waf.tf`: Web ACL regional e associação ao ALB.
- `variables.tf`: configurações ajustáveis.
- `outputs.tf`: IDs dos recursos criados.
- `terraform.tfvars.example`: exemplo de valores locais.
- `tests/`: testes de rede, ALB, ASG, adoção, SNS e WAF com provedor simulado.
- `.terraform.lock.hcl`: versão e hashes do provedor instalado.

- Região padrão: `us-east-1`, configurável em `terraform.tfvars`.
- VPC: `10.0.0.0/16`; sub-redes: `10.0.1.0/24` e `10.0.2.0/24`, em duas zonas.
- Rota `0.0.0.0/0` para o Internet Gateway, associada às duas sub-redes.
- Tags `Name`, `Project` e `ManagedBy`.
- Nomes padrão: `tes-vpc`, `tes-subnet-public`, `tes-igw`, `tes-rt-public`
  e `tes-sg-web`, com prefixo configurável por `project_name`.
- As sub-redes não atribuem IP público automaticamente. No modo público do ASG,
  o Launch Template atribui o IP às novas EC2 para saída; a entrada web usa o ALB.

A autenticação usa o perfil AWS ou as credenciais temporárias do ambiente.
Não coloque credenciais nos arquivos Terraform. `.env.local` não é carregado.
A região usada é `aws_region` do Terraform, não a variável da aplicação.

`variables.tf` declara os valores padrão; `terraform.tfvars` define os valores
locais da implantação. Esses valores não precisam entrar no `.env.local` do Next.js.

| Variável | Padrão | Uso |
| --- | --- | --- |
| `aws_region` | `us-east-1` | Região da infraestrutura |
| `project_name` | `tes` | Prefixo dos nomes e tag Project |
| `availability_zone` | `null` | Opcional; a AWS seleciona uma zona |
| `secondary_availability_zone` | `us-east-1b` | Segunda zona, diferente da primeira |
| `admin_ipv4_cidr` | `null` | Opcional; IPv4 `/32` autorizado para SSH |
| `enable_alb` | `false` | Ativa ALB e alarmes de disponibilidade |
| `restrict_ec2_to_alb` | `false` | Restringe a entrada web da EC2 ao SG do ALB |
| `create_application_ami` | `false` | Captura uma AMI da EC2 preparada |
| `enable_autoscaling` | `false` | Ativa Launch Template, ASG e escala |
| `autoscaling_capacity` | `1/1/2` | Capacidades mínima, desejada e máxima |
| `alarm_notification_email` | `null` | Destinatário SNS, com confirmação por e-mail |
| `enable_waf` | `false` | Ativa WAF regional no ALB |
| `waf_mode` | `count` | Observação ou aplicação de bloqueios (`block`) |

O exemplo mantém os serviços opcionais desativados para configuração explícita.
O ambiente validado usa ALB/ASG/WAF ativos, WAF em `block`, entrada web restrita
ao ALB e capacidade `1/1/2`. O ASG está fora do modo de adoção, que já foi concluído.
Os demais parâmetros estão descritos em `variables.tf`.

Selecione o perfil no terminal com `$env:AWS_PROFILE = "tes-projeto"`.

## Validação local

Na raiz do projeto:

```powershell
terraform -chdir=infra/terraform init -backend=false -lockfile=readonly
terraform -chdir=infra/terraform fmt -check -recursive
terraform -chdir=infra/terraform validate
terraform -chdir=infra/terraform test
python -B -m unittest discover -s infra/autoscaling/tests -v
```

O `init` baixa o provedor e precisa de Internet. Os testes usam provedor AWS
simulado e não precisam de credenciais nem criam recursos na conta.
Os seis testes de inicialização exigem Python 3 e Bash e simulam download,
assinatura e instalação do agente.

## Aplicação na AWS

Com credenciais autorizadas configuradas, confirme a conta e as restrições
do laboratório. Na raiz do repositório, use o estado e os parâmetros do ambiente
existente. Não copie o exemplo sobre o `terraform.tfvars` ativo:

```powershell
aws sts get-caller-identity
terraform -chdir=infra/terraform init -lockfile=readonly
terraform -chdir=infra/terraform plan "-out=infra.tfplan"
# Após revisar as ações propostas pelo plano:
terraform -chdir=infra/terraform apply "infra.tfplan"
terraform -chdir=infra/terraform output
```

O `plan` consulta a AWS e mostra as mudanças; requer credenciais.
O `apply` executa o plano salvo. Gere outro plano se alterar a configuração.
O Terraform não adota recursos existentes apenas pelas tags; recursos criados
fora dele precisam de importação ou do procedimento de adoção apropriado.
A captura da AMI reinicia a origem e cria snapshots. Atualizar o Launch Template
afeta os próximos lançamentos; as EC2 existentes exigem atualização planejada.

## Grupo de segurança

| Destino | Entrada TCP | Origem e uso |
| --- | --- | --- |
| ALB | 80 e 443 | Internet; HTTP redireciona para HTTPS |
| EC2 | 443 | SG do ALB, com `restrict_ec2_to_alb = true` |
| EC2 original, opcional | 22 | IPv4 administrativo `/32` para SSH |
| RDS (`tes-sg-rds`) | 5432 | SG da EC2 da aplicação; sem acesso público |

A porta 3000 não é liberada. Para incluir SSH, defina `admin_ipv4_cidr`
em `terraform.tfvars` com o IP público real do administrador seguido de `/32`.
O padrão `null` mantém SSH fechado. Alterar o IP ou voltar a `null` atualiza
as regras gerenciadas no próximo apply. As novas EC2 do ASG usam um SG exclusivo,
sem entrada SSH nem par de chaves SSH, e exigem IMDSv2. A saída IPv4 permite
instalar dependências e acessar os serviços AWS.

O perfil existente `ec2-app-role` precisa das permissões da aplicação e de
`CloudWatchAgentServerPolicy`. O módulo não altera essa role compartilhada.
O operador precisa das permissões dos recursos ativados e de `iam:PassRole`
para a role das EC2. Perfil IAM, certificado ACM, DNS, Cognito e bucket S3
são configurados separadamente.

## Estado e trabalho em equipe

O estado é local (`terraform.tfstate`) e não deve ir para o Git. Preserve-o
entre execuções: é ele que relaciona os arquivos aos recursos da conta.
`terraform.tfvars`, planos e `.terraform/` também são ignorados.
Versione `.terraform.lock.hcl`, que fixa a versão do provedor.

Mantenham um responsável por aplicar alterações de cada vez usando o mesmo estado.
Não apliquem a infraestrutura com um estado vazio em outro computador.
Compartilhem `vpc_id` e os SGs da EC2 adotada e das novas EC2 com a frente de banco
para configurar o acesso ao RDS. A adoção da EC2 original pelo ASG já foi concluída
e está registrada no documento de arquitetura.

## Cognito e perfil

As contas e o perfil usam os atributos do User Pool existente; os metadados
da mídia são armazenados separadamente no PostgreSQL.
Configure `name`, `email`, `custom:description` e `custom:avatar_key`, incluindo
as permissões de leitura/escrita do App Client. Username e email são somente
leitura na aplicação atual. Cognito é regional e não fica dentro da VPC.

A IAM Role do servidor precisa de `cognito-idp:ListUsers` para o cadastro e
`cognito-idp:AdminGetUser` para a data de criação, restritos ao User Pool.
Consulte [Cognito](cognito/README.md) para a configuração completa.

## S3 (galeria)

- O ambiente usa o bucket privado `tes-app-es2`, com acesso aos objetos por
  URLs pré-assinadas.
- O CORS aplicado separadamente está em [s3/cors.json](s3/cors.json): permite
  a origem HTTPS do novo domínio e mantém a origem HTTPS antiga na transição,
  com `PUT`, `GET`, `HEAD` e `ETag` exposto. Para desenvolvimento local, configure
  a origem `http://localhost:3000` no bucket de desenvolvimento.
- Identidade do servidor com `s3:ListBucket` no bucket e `s3:PutObject`,
  `s3:GetObject` e `s3:DeleteObject` em `uploads/*` e `avatars/*`.
- Prefixo por usuário (`uploads/{userId}/`), verificado no servidor antes de
  assinar ou excluir. Metadados de mídia ficam no PostgreSQL do RDS, não no S3.
- Fotos de perfil em `avatars/{userId}/`, com URL assinada e remoção da foto
  anterior; a chave fica em `custom:avatar_key` no Cognito.
- Configurar `S3_BUCKET` e a região na aplicação. CORS não torna os objetos públicos.
- Para os metadados, configurar `DATABASE_URL` com o endpoint PostgreSQL do RDS
  e `DATABASE_SSL_CA` com o certificado CA da AWS, se necessário. Aplicar
  `infra/database/001_file_metadata.sql` e
  `infra/database/002_file_metadata_fields.sql` uma vez, nesta ordem.

## Banco de dados (RDS PostgreSQL)

O RDS foi criado no console da AWS, fora do Terraform: não há recursos `aws_db_*`, nem as sub-redes
privadas, em `infra/terraform`. Um `terraform apply` não altera esses recursos, mas eles precisam ser
importados antes de serem gerenciados por código.

| Recurso | Configuração |
| --- | --- |
| Sub-redes privadas | `10.0.3.0/24` (`us-east-1a`) e `10.0.4.0/24` (`us-east-1b`), na VPC `tes-vpc` |
| Tabela de rotas | `tes-rtb-db-private`, apenas com a rota local |
| DB Subnet Group | `tes-db-subnet-group`, com as duas sub-redes privadas |
| Security Group | `tes-sg-rds`: TCP 5432 a partir do Security Group da EC2; sem acesso público |
| Instância | `tes-rds-postgres`, PostgreSQL 18, `db.t4g.micro`, 20 GiB, Single-AZ |
| Banco | `tesapp` |

Como configurar a aplicação, em cada EC2:

1. Em `.env.local`, definir `DATABASE_URL` com o endpoint privado do RDS e
   `DATABASE_SSL_CA` com o certificado CA da AWS em PEM (use `\n` nas quebras de linha). A aplicação
   valida o certificado, então sem a CA a conexão é recusada.
2. Aplicar as migrations, nesta ordem, a partir de uma EC2, pois o banco não é acessível pela internet:

```bash
sudo apt install -y postgresql-client
psql "$DATABASE_URL" -f infra/database/001_file_metadata.sql
psql "$DATABASE_URL" -f infra/database/002_file_metadata_fields.sql
```

3. Reiniciar o serviço: `sudo systemctl restart nextapp`.

A senha do banco e o `.env.local` não vão para o Git nem para imagens (AMI) de máquina.
Novas EC2 do Auto Scaling precisam estar no Security Group autorizado em `tes-sg-rds` e receber
`DATABASE_URL` e `DATABASE_SSL_CA`; sem `DATABASE_URL`, as rotas de metadados respondem 503.

## Processamento de vídeo

A fila e os workers de vídeo ficam em `terraform/video_*.tf`, atrás de
`enable_video_processing = false`. O funcionamento está em
[Processamento de vídeo](../docs/processamento-de-video.md).

| Variável | Padrão | Uso |
| --- | --- | --- |
| `enable_video_processing` | `false` | Cria fila, DLQ, notificação do bucket, IAM, SG, Launch Template, ASG e alarmes |
| `media_bucket_name` | `tes-app-es2` | Bucket existente da galeria |
| `video_worker_ami_id` | `null` | AMI dos workers; `null` usa o Ubuntu 24.04 da Canonical |
| `video_worker_instance_type` | `t3.small` | `t3.small`, `t3.medium` ou `c5.large` |
| `video_worker_max_instances` | `2` | Máximo de workers; o mínimo é 0 |
| `video_worker_repository_url` / `_ref` | repositório da equipe / `main` | Código clonado no boot |
| `video_worker_database_url_parameter` | `/tes/video-worker/database-url` | Parâmetro SecureString do SSM com a `DATABASE_URL` |
| `video_renditions` | `720,480` | Qualidades geradas |
| `video_worker_node_version` | `22.23.1` | Node.js instalado nos workers |

Os workers usam as mesmas sub-redes do Auto Scaling da aplicação
(`autoscaling_use_public_subnets` ou as duas sub-redes privadas).

Antes de ativar:

1. Conferir as notificações atuais do bucket, porque o recurso substitui todas:
   `aws s3api get-bucket-notification-configuration --bucket tes-app-es2`.
2. Criar o parâmetro com a conexão do banco, fora do Terraform:
   `aws ssm put-parameter --name /tes/video-worker/database-url --type SecureString --value 'postgresql://...'`.
3. Aplicar `infra/database/003_video_processing.sql` no RDS.
4. Depois do apply, liberar a porta 5432 no Security Group do RDS a partir da
   saída `video_worker_security_group_id`.
5. O operador precisa de permissão para criar IAM Role, política e instance profile
   (`iam:CreateRole`, `iam:PutRolePolicy`, `iam:CreateInstanceProfile`, `iam:PassRole`).

A role dos workers é nova e separada: não altera a `ec2-app-role` compartilhada.

A aplicação também precisa, na `ec2-app-role` (administrada fora do Terraform),
de `s3:GetObject` e `s3:DeleteObject` em `processed/*`: a leitura para os links
das versões funcionarem no navegador e a exclusão para apagar as versões junto
com o vídeo. O `s3:ListBucket` no bucket ela já tem.

## Validação realizada

Foram aprovados 47 cenários Terraform com AWS simulada e seis testes de
inicialização do agente. Na AWS, foram exercitados os gatilhos de CPU e RAM,
a criação da segunda EC2, o acesso pelo ALB, as notificações por e-mail,
a substituição de uma instância parada e o WAF em `count` e `block`.
Os resultados completos, incluindo as verificações da aplicação, ficam
centralizados em [Validações realizadas](../docs/arquitetura.md#validações-realizadas).
