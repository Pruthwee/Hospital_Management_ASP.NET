# HospitalManagWithBlocker: deployment guide (Azure AKS, Windows containers)

HospitalManagWithBlocker is an ASP.NET Web Forms application (.NET Framework 4.5.2, project `Code/DBProject/Clinic Management System.csproj`) that runs on IIS and talks to SQL Server. This guide builds its Windows container image, pushes it to Azure Container Registry (ACR) or Docker Hub and deploys it to Azure Kubernetes Service (AKS).

## 1. Prerequisites and system requirements

- Docker with **Windows containers** enabled (Docker Desktop in Windows-containers mode, or a Windows Server container host) to build the image. A Linux Docker engine cannot build it.
- Azure CLI (`az`) and `kubectl`, and an Azure subscription (`az login`).
- An Azure Container Registry, or a Docker Hub account.
- An AKS cluster with a **Windows node pool** (section 5).
- An Azure Cache for Redis instance (the session store) and a SQL Server the application can reach (the database; neither is created by this project).
- Windows Server image: the build stage runs on `mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022` (Windows Server 2022, LTSC 2022, the latest release compatible with .NET Framework 4.8). The runtime stage is `mcr.microsoft.com/dotnet/framework/aspnet:4.5.2`, the base image of the job. **The host OS version of the Windows nodes must match the Windows Server version of the runtime image** (ltsc2022 nodes for ltsc2022 images; a mismatch needs Hyper-V isolation or fails to start).
- Licensing: Windows Server container images are subject to the Windows Server container licence; the host nodes need a valid Windows Server licence (included in AKS Windows node pools).

## 2. What was changed for the container

| Topic | Change |
|---|---|
| Session state | `Web.config` `sessionState` is now `mode="Custom"` with `Microsoft.Web.Redis.RedisSessionStateProvider` (NuGet `Microsoft.Web.RedisSessionStateProvider` 3.0.2 and `StackExchange.Redis.StrongName` 1.2.6). The connection string comes from `REDIS_CONNECTION_STRING` through `DBProject.DAL.RedisSessionSettings.GetConnectionString`. The `Session[...]` calls of the pages are unchanged; they now run against Redis, so every pod replica shares the sessions. |
| Configuration transforms | `Web.Debug.config` and `Web.Release.config` (XDT build-time transforms) are removed. `compilation debug` is `false`, which is what the Release transform produced. `DAL/myDAL.cs` reads the connection string from `ConnectionStrings__sqlCon1` and falls back to `Web.config`'s `sqlCon1`. |
| Dockerfile | Multi-stage Windows build (restore, one web publish, runtime image). `.dockerignore` keeps `bin/`, `obj/`, symbols and sources out. |
| Health check | `GET /health` (`HealthHandler.cs`, registered in `Web.config` `system.webServer/handlers`) answers `{"status":"Healthy"}` from start-up for as long as IIS runs; it needs no session. |

## 3. Local setup with Docker Compose

The compose file holds only the application. Set the two values in your shell, they are never written in a file:

```powershell
$env:REDIS_CONNECTION_STRING = "<name>.redis.cache.windows.net:6380,password=...,ssl=True,abortConnect=False"
$env:ConnectionStrings__sqlCon1 = "Data Source=<sql host>;Initial Catalog=DBProject;User ID=...;Password=..."
docker compose up --build
```

The application is at http://localhost:8080 and the health check at http://localhost:8080/health. IIS logs go to `./logs`, and `./config` is mounted at `C:\app-config`.

## 4. Build and push the image

Run from the repository root:

- Linux/macOS shell: `./scripts/build-push.sh` (needs a Windows-container capable Docker engine)
- Windows: `scripts\build-push.bat`

The script asks for the registry (1 = Azure ACR with `az acr login --name <ACR_NAME>`, 2 = Docker Hub), the repository, and the `IMAGE_TAG` (empty means `latest`), then runs `docker build -f Dockerfile -t <registry>/<repo>:<tag> .` and `docker push`. The image name is the lower-cased project name, `hospitalmanagwithblocker`.

Alternative that avoids a local Windows engine: `az acr build --registry <acr> --image hospitalmanagwithblocker:<tag> --platform windows .`

## 5. Azure AKS: prerequisites, cluster setup and kubectl

```bash
az login
az group create --name <rg> --location <region>
az acr create --resource-group <rg> --name <acr> --sku Standard
# Windows node pools need Azure CNI and a Windows admin password
az aks create --resource-group <rg> --name <cluster> --network-plugin azure --node-count 2 \
  --windows-admin-username azureuser --windows-admin-password '<strong password>' \
  --enable-addons ingress-appgw --appgw-name <gateway> --appgw-subnet-cidr 10.225.0.0/16 --attach-acr <acr>
az aks nodepool add --resource-group <rg> --cluster-name <cluster> --name npwin --os-type Windows \
  --os-sku Windows2022 --node-vm-size Standard_D4s_v3 --node-count 2
az aks get-credentials --resource-group <rg> --name <cluster>
kubectl get nodes -o wide
```

The Application Gateway Ingress Controller add-on (`ingress-appgw`) serves `kubernetes/ingress.yaml`. `--attach-acr` lets the nodes pull from ACR without an image pull secret.

Limits of Windows containers on Kubernetes: Windows pods run only on Windows nodes (the Deployment has `nodeSelector: kubernetes.io/os: windows`); images are large (5 to 8 GB) and pods start slowly; there is no privileged mode or host networking; resource limits are less exact than on Linux; Windows pools need Azure CNI; the Linux system pool stays necessary.

## 6. Deploy to AKS

Run `./scripts/deploy-image.sh` (or `scripts\deploy-image.bat`) from the repository root. It asks for the resource group, the cluster name, the image URI (full path with registry and tag) and the two secret values (`REDIS_CONNECTION_STRING`, `ConnectionStrings__sqlCon1`, read without echo). It then: configures kubectl with `az aks get-credentials`, checks `kubectl cluster-info`, applies `namespace.yaml`, creates the Secret `hospitalmanagwithblocker-secrets` (`kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`), fills `{{IMAGE_URI}}` in `deployment.yaml` with `sed`, applies deployment, service and ingress, waits for `kubectl rollout status deployment/hospitalmanagwithblocker -n hospitalmanagwithblocker`, and shows `kubectl get pods,svc,ingress` and the application URL.

The manifests:

- `kubernetes/namespace.yaml`: Namespace `hospitalmanagwithblocker`.
- `kubernetes/deployment.yaml`: 2 replicas, Windows `nodeSelector`, container port 80, the secrets from the Secret by `secretKeyRef`, requests 250m/512Mi and limits 500m/1Gi, liveness and readiness probes `GET /health` on port 80 (initial delays 60 s and 30 s, because IIS on Windows starts slowly).
- `kubernetes/service.yaml`: ClusterIP `hospitalmanagwithblocker-service`, port 80 to 80.
- `kubernetes/ingress.yaml`: Application Gateway Ingress (`kubernetes.io/ingress.class: azure/application-gateway`) for `hospitalmanagwithblocker.example.com`; change the host to your own DNS name.

Rollback if a deployment fails: `kubectl rollout undo deployment/hospitalmanagwithblocker -n hospitalmanagwithblocker`; inspect with `kubectl describe pod` and `kubectl logs`.

## 7. Configuration management and environment variables

| Variable | Purpose | Where it comes from |
|---|---|---|
| `REDIS_CONNECTION_STRING` | Azure Cache for Redis, session state (needs `ssl=True`, port 6380) | Secret `hospitalmanagwithblocker-secrets` |
| `ConnectionStrings__sqlCon1` | SQL Server connection string, overrides `sqlCon1` of `Web.config` | Secret `hospitalmanagwithblocker-secrets` |
| `ASPNET_ENVIRONMENT` | `Production` | Dockerfile / Deployment |

The aspnet image starts IIS through `ServiceMonitor.exe`, which passes the container's environment variables to the IIS application pool; that is how the application reads them. Without `REDIS_CONNECTION_STRING` the application fails at the first session access with "REDIS_CONNECTION_STRING is not set."

For an Azure Key Vault based setup, install the Secrets Store CSI driver add-on (`az aks enable-addons --addons azure-keyvault-secrets-provider`), use Workload Identity and a `SecretProviderClass` that syncs the two secrets to `hospitalmanagwithblocker-secrets`; the Deployment then needs no change. Note that the Secrets Store CSI driver on Windows nodes needs a recent AKS version.

## 8. Security considerations and best practices

- Never put credentials in `Web.config`, the image or the repository; use the Kubernetes Secret (or Key Vault). The SQL connection string with a password belongs only in `ConnectionStrings__sqlCon1`. `Web.config` keeps the old local `Integrated Security` string, which only works for a local SQL Express.
- Use a SQL login or Azure AD workload identity rather than Windows integrated security (Windows containers are not domain joined without gMSA).
- Terminate TLS at the Application Gateway (add a certificate and `appgw.ingress.kubernetes.io/ssl-redirect: "true"`), and use Redis with `ssl=True`. Use Standard or Premium Redis for production.
- Restrict network access with network policies and private endpoints for SQL and Redis; scan the image in ACR with Microsoft Defender for Containers; rebuild regularly for Windows patches.
- Windows IIS containers run the entry point as an administrator account; the application pool itself runs unprivileged.

## 9. Troubleshooting

- **Pod failures** (`ImagePullBackOff`, `ContainerCreating` for minutes, `CrashLoopBackOff`): check `kubectl describe pod -n hospitalmanagwithblocker`. Large Windows images take minutes to pull. `no matching nodes` or Pending means no Windows pool or an OS version mismatch. `ImagePullBackOff` against ACR: run `az aks update --attach-acr`.
- **Readiness fails**: `kubectl exec -it <pod> -n hospitalmanagwithblocker -- powershell` and call `Invoke-WebRequest http://localhost/health`; check that the `sessionState` provider assembly is in `C:\inetpub\wwwroot\bin`.
- **500 error on the first page**: missing `REDIS_CONNECTION_STRING` or an unreachable Redis (firewall, port 6380, `abortConnect=False`), or an unreachable SQL Server.
- **Service issues**: `kubectl get endpoints hospitalmanagwithblocker-service -n hospitalmanagwithblocker` must list pod IPs; labels `app: hospitalmanagwithblocker` must match.
- **Ingress problems**: `kubectl describe ingress`, check the AGIC pod logs in `kube-system` and the Application Gateway backend health; the host `hospitalmanagwithblocker.example.com` must resolve to the gateway's public IP.

## 10. Scaling and management

- Manual: `kubectl scale deployment/hospitalmanagwithblocker -n hospitalmanagwithblocker --replicas=4`.
- HPA: `kubectl autoscale deployment hospitalmanagwithblocker -n hospitalmanagwithblocker --cpu-percent=70 --min=2 --max=10`; the Windows pool also needs the cluster autoscaler (`az aks nodepool update --enable-cluster-autoscaler`). Scale out is safe because sessions are in Redis.
- Rolling updates: change the image with `kubectl set image deployment/hospitalmanagwithblocker hospitalmanagwithblocker=<new image> -n hospitalmanagwithblocker`; follow with `kubectl rollout status`; history with `kubectl rollout history`; revert with `kubectl rollout undo`.

## 11. .NET Framework notes

- Runtime: IIS with ASP.NET 4.x, application pool in integrated mode. There is no Kestrel; tune IIS (application pool recycling, `maxConcurrentRequestsPerCPU`) through `Web.config` or `appcmd` in the Dockerfile. The garbage collector can be set to server mode with `<gcServer enabled="true"/>` in `Web.config` `runtime`; keep the pod limits (1 Gi) in mind, workstation GC is the safer default for these limits.
- Monitoring: Application Insights is already part of the project (`ApplicationInsights.config`); set the instrumentation key there or through your own configuration, and use Container insights in AKS.
- The image runs IIS on port 80 (a Windows image keeps port 80). The application stays a Web Forms app; the Redis session provider needs only objects that can be serialized (the pages store `int` and `string` values).
- Security: add HTTPS redirection and security headers (`X-Content-Type-Options`, `X-Frame-Options`, `Content-Security-Policy`) in `Web.config` `system.webServer/httpProtocol/customHeaders`; the application has its own login in `SignUp.aspx` (no ASP.NET membership), so protect pages that require a signed-in user; configure CORS only if an API is exposed; for data protection, keep the machine key identical on all replicas if ViewState or forms authentication is used (set `<machineKey>` from a Secret).
- Build note: `mcr.microsoft.com/dotnet/framework/aspnet:4.5.2` is the base image required for this job; make sure that tag is available to your registry or mirror, otherwise move the final stage to the nearest `aspnet:4.8-windowsservercore-ltsc2022` image (the application is compatible).
- The build was not run here (a Linux machine without MSBuild web targets and Windows Docker): the image, the pushed image and the deployment are untested.
