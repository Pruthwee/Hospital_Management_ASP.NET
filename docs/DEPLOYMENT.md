# HospitalManagementWithBlocker - Deployment Guide (AWS EKS, Windows containers)

HospitalManagementWithBlocker is an ASP.NET Web Forms application on the full .NET Framework 4.5.2, hosted by IIS. It runs in a **Windows container** and needs a **Windows node group** in the EKS cluster.

| Item | Value |
| --- | --- |
| Runtime image | `mcr.microsoft.com/dotnet/framework/aspnet:4.5.2` (IIS, port 80) |
| Build image | `mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022` (Windows Server 2022 / LTSC 2022) |
| Health endpoint | `GET /health` answers `{"status":"Healthy"}` (added with this containerization, see `Code/DBProject/HealthCheckHandler.cs`) |
| Entry page | `/SignUp.aspx` (the project has no `Default.aspx`; `/` is not a page) |
| Name used everywhere | `hospital-management-with-blocker` |

## 1. Prerequisites and system requirements

- Docker with **Windows containers mode** on a Windows Server 2022 / Windows 10/11 build compatible with the image (the host OS version must match the container's Windows Server version, see "Windows containers" below). A Windows image cannot be built or run on Linux/macOS.
- AWS CLI v2 configured (`aws configure` or SSO), `kubectl`, and `eksctl`.
- IAM permissions: ECR (`ecr:GetAuthorizationToken`, `ecr:CreateRepository`, `ecr:DescribeRepositories`, `ecr:BatchCheckLayerAvailability`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage`) and EKS (`eks:DescribeCluster`, plus an access entry or `aws-auth` mapping for your user/role in the cluster).
- An external SQL Server database (the schema is in `Hospital_mgmt_MSSQL.sql` and `Database Files/`) and an Amazon ElastiCache for Redis cluster in the cluster's VPC. Neither is created by these files.
- Disk: Windows Server Core based images are several GB; allow 40 GB or more on the build host and on each node.

## 2. Windows containers: limits and licensing

- The image is based on Windows Server 2022 (LTSC 2022). The Windows nodes (AMI family `WINDOWS_CORE_2022_x86_64`) and a Windows build host must run a compatible OS version; process-isolation Windows containers fail to start on a different build.
- Windows Server container images are licensed under the Windows Server license terms (host licensing applies); read the Microsoft base image license before redistributing the image.
- On Kubernetes, Windows containers run **only on Windows nodes**. `deployment.yaml` has `nodeSelector: kubernetes.io/os: windows`. A cluster needs a Windows managed node group, and Windows support enabled in the VPC CNI (`enable-windows-ipam`).
- Limits: no privileged containers, no Linux-only features, large images and slow first pull (the deploy script waits up to 15 minutes), no `runAsNonRoot`/Linux security contexts, fewer metrics, and the runtime stage cannot add health-check tools (the platform probes `/health`).
- The .NET Framework application keeps running as `ContainerAdministrator` inside the container: the non-root-user rule is for Linux containers only.

## 3. Local setup with Docker Compose

`docker-compose.yml` has one service, the application. The database and Redis are external and reached through environment variables, which compose takes from your shell (they hold credentials, so they are not in the file):

```powershell
$env:ConnectionStrings__sqlCon1 = "Server=<host>,1433;Database=DBProject;User Id=<user>;Password=<password>;"
$env:REDIS_CONNECTION_STRING   = "<redis-host>:6379,ssl=false,abortConnect=false"
docker compose up --build
```

The application is on http://localhost:8080/SignUp.aspx and the health check on http://localhost:8080/health. Logs go to `./logs` and external config files can be put in `./config`.

## 4. Build and push

Run from the repository root (the build context is always `.`):

- Linux/macOS/Git Bash: `./scripts/build-push.sh`
- Windows: `scripts\build-push.bat`

The scripts ask for the registry (1. AWS ECR, 2. Docker Hub), then its details, then `IMAGE_TAG` (empty means `latest`). For ECR they log in with `aws ecr get-login-password ... | docker login --username AWS --password-stdin`, create the repository when it is missing, and push. Image and tag names are lower-cased and sanitized.

### What the Dockerfile does

1. Build stage (SDK image, never shipped): copies the solution, project file and `packages.config`, runs `nuget restore`, then `msbuild` publishes the Web Forms site to `C:\publish` (`DeployOnBuild`, `WebPublishMethod=FileSystem`). The 4.5.2 reference assemblies are fetched from NuGet (`Microsoft.NETFramework.ReferenceAssemblies.net452`) in case the SDK image lacks that targeting pack.
2. The Redis session state provider and its client (restored by NuGet) are copied into `bin\` because Web.config loads the provider by name. PDB files are removed.
3. Runtime stage `mcr.microsoft.com/dotnet/framework/aspnet:4.5.2`: copies `C:\publish` to `C:\inetpub\wwwroot`. No source, `.cs`, `.csproj`, PDB or `obj`/`bin` leftovers of the build; `.dockerignore` keeps the context small. The image has no `HEALTHCHECK` instruction and no extra tools.

## 5. Configuration management and environment variables

| Variable | Purpose | Where it comes from |
| --- | --- | --- |
| `ConnectionStrings__sqlCon1` | SQL Server connection string; overrides the `sqlCon1` entry of Web.config (`DAL/myDAL.cs`) | Kubernetes Secret `hospital-management-with-blocker-secrets` |
| `REDIS_CONNECTION_STRING` | ElastiCache Redis for the distributed session state (`RedisSessionSettings.cs`), for example `my-cluster.abc123.cache.amazonaws.com:6379,ssl=true,abortConnect=false` | the same Secret |
| `ASPNETCORE_ENVIRONMENT` | `Production`; no effect on .NET Framework, kept for parity | Dockerfile / deployment.yaml |

IIS passes the container's environment variables to the application pool (the base image's `ServiceMonitor` entry point does this). The Web.config `sqlCon1` entry (local SQL Express with integrated security) holds no password and stays as the development fallback; in a container it is always overridden.

Session state: Web.config now uses `<sessionState mode="Custom">` with `Microsoft.Web.Redis.RedisSessionStateProvider`, so `Session[...]` data survives pod restarts and is shared by the replicas. Session values (`int` and `string`) are serializable. Open the ElastiCache security group to the EKS node security group on port 6379. The app throws `REDIS_CONNECTION_STRING is not set.` when the variable is missing.

Web.Debug.config / Web.Release.config transforms still run at publish time, but environment-specific values are not baked into the image.

## 6. Kubernetes on AWS EKS

### Cluster setup and kubectl configuration

```bash
eksctl create cluster --name hospital-eks --region us-east-1 --managed=false --without-nodegroup   # or use your own cluster
eksctl utils install-vpc-controllers --cluster hospital-eks --region us-east-1 --approve
eksctl create nodegroup --cluster hospital-eks --region us-east-1 --name windows-ng \
  --node-ami-family WindowsServer2022CoreContainer --nodes 2 --node-type t3.xlarge
# A Linux node group is also needed for the AWS Load Balancer Controller and CoreDNS.
aws eks update-kubeconfig --region us-east-1 --name hospital-eks
kubectl get nodes -L kubernetes.io/os
```

Install the AWS Load Balancer Controller (Helm) so the Ingress creates an ALB.

### Deploy

`./scripts/deploy-image.sh` (or `scripts\deploy-image.bat`) asks for the AWS region, the cluster name and the full image URI, asks for the two credentials without echo, runs `aws eks update-kubeconfig`, `kubectl cluster-info`, applies the manifests in order (namespace, Secret, deployment, service, ingress), waits with `kubectl rollout status deployment/hospital-management-with-blocker -n hospital-management-with-blocker` and prints the pods, services, ingress and the URL.

### The manifests (`kubernetes/`)

- `namespace.yaml`: Namespace `hospital-management-with-blocker`, label `name`.
- `deployment.yaml`: 2 replicas, `nodeSelector kubernetes.io/os: windows`, container port 80, image `"{{IMAGE_URI}}"` (filled in by the script), both credentials from the Secret `hospital-management-with-blocker-secrets` (`secretKeyRef`), requests 250m/512Mi, limits 500m/1Gi, liveness and readiness `httpGet /health` on port 80 (long initial delays: IIS and Web Forms compile on first start).
- `service.yaml`: ClusterIP `hospital-management-with-blocker-service`, port 80 to 80.
- `ingress.yaml`: AWS Load Balancer Controller annotations (`kubernetes.io/ingress.class: alb`, `alb.ingress.kubernetes.io/scheme: internet-facing`), host `hospital-management-with-blocker.example.com`, path `/` to the service. Replace the host with your domain; the ALB target health check uses `/health`.

Unlike a Linux workload, scheduling needs Windows capacity: `kubectl describe pod` showing `0/N nodes are available: ... didn't match Pod's node selector` means there is no Windows node.

## 7. Troubleshooting

- **Pod Pending**: no Windows node, or not enough CPU/memory. `kubectl describe pod -n hospital-management-with-blocker`.
- **ImagePullBackOff / ContainerCreating for long**: the first pull of a Windows image takes minutes; check ECR permissions on the node role (`AmazonEC2ContainerRegistryReadOnly`), the image URI, and the Windows build match (`ltsc2022` image on `WindowsServer2022` nodes).
- **CrashLoopBackOff or probe failures**: `kubectl logs`, then check `/health`; if `/health` works but pages fail with HTTP 500, check `REDIS_CONNECTION_STRING` and the Redis security group, and `ConnectionStrings__sqlCon1` and the SQL Server network access.
- **Service**: `kubectl get endpoints -n hospital-management-with-blocker`; the selector is `app: hospital-management-with-blocker`.
- **Ingress / ALB has no address**: the AWS Load Balancer Controller is missing or lacks IAM permissions (`kubectl logs -n kube-system deployment/aws-load-balancer-controller`); subnets need the `kubernetes.io/role/elb` tag. `/` is not a page (403); browse `/SignUp.aspx`.
- **Build fails with missing reference assemblies / MSB3644**: check the reference assemblies step in the Dockerfile. The package versions of the Redis provider (`Microsoft.Web.RedisSessionStateProvider` 2.2.6, `StackExchange.Redis.StrongName` 1.2.6) are in `packages.config`.

## 8. Scaling and management

- Scale: `kubectl scale deployment/hospital-management-with-blocker -n hospital-management-with-blocker --replicas=4`. Scaling beyond one replica is safe because the session is in Redis.
- HPA (needs metrics-server on a Linux node):
  `kubectl autoscale deployment hospital-management-with-blocker -n hospital-management-with-blocker --cpu-percent=70 --min=2 --max=10`
- Rolling update: build and push a new tag, rerun the deploy script (or `kubectl set image deployment/hospital-management-with-blocker hospital-management-with-blocker=<new-uri> -n hospital-management-with-blocker`); watch with `kubectl rollout status`.
- Rollback: `kubectl rollout undo deployment/hospital-management-with-blocker -n hospital-management-with-blocker`; history with `kubectl rollout history`.
- Node group: `eksctl scale nodegroup --cluster <name> --name windows-ng --nodes 3`.

## 9. Security considerations and best practices

- Credentials only in the Secret `hospital-management-with-blocker-secrets` (and in your shell for compose); never in the image, Web.config or Git. Prefer AWS Secrets Manager with the External Secrets Operator or the Secrets Store CSI driver, and IRSA for AWS API access. Encrypt Kubernetes Secrets with a KMS key.
- Use TLS: ElastiCache in-transit encryption (`ssl=true`), SQL Server `Encrypt=True`, and an ACM certificate on the ALB (`alb.ingress.kubernetes.io/certificate-arn`, `listen-ports`, `ssl-redirect`).
- Restrict security groups: SQL Server and Redis reachable only from the nodes.
- Scan the image (ECR scanning), patch the base image regularly: .NET Framework 4.5.2 reached end of support in 2022, and the base image tag is fixed by this job; plan an upgrade to 4.8.
- Remove `debug="true"` in Web.config for production (the Release transform does it at publish).

## 10. .NET notes

- Runtime settings: IIS app pool defaults; tune recycling and the number of worker processes in `applicationHost.config` if needed. There is no Kestrel or `ASPNETCORE_URLS` on .NET Framework: IIS listens on port 80. The garbage collector can be tuned in Web.config (`<gcServer enabled="false"/>`, `<gcConcurrent enabled="true"/>` under `<runtime>`); container memory limits are 1Gi.
- Monitoring: Application Insights 2.2.0 is in the project (`ApplicationInsights.config`, no instrumentation key is stored); set the key through your own configuration before enabling it.
- Security: set security headers (`X-Content-Type-Options`, `X-Frame-Options`, HSTS) in `<system.webServer><httpProtocol><customHeaders>`; keep forms/Session cookies `HttpOnly` and `Secure` behind HTTPS (`<httpCookies httpOnlyCookies="true" requireSSL="true"/>`); add authentication and authorization (the pages today trust the session id), CORS only for known origins, and persist data-protection/machineKey values consistently across replicas (set a fixed `<machineKey>` from a Secret for ViewState and forms authentication, otherwise each pod has its own keys).
- Not compiled or run here: the project needs Windows' MSBuild and the Web Application targets; this Linux workspace stops with MSB4019 (`Microsoft.WebApplication.targets` not found). The Dockerfile, the image, the manifests and the NuGet/Redis packages were not built, deployed or tested here.
