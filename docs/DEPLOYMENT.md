# HospitalManagWithBlockeGcp: deployment to GCP GKE

HospitalManagWithBlockeGcp is an ASP.NET Web Forms application (Clinic Management System) on .NET Framework 4.5.2, built with MSBuild and served by IIS. It runs as a **Windows container**: the build stage is `mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022` (Windows Server 2022, LTSC 2022), the runtime stage is `mcr.microsoft.com/dotnet/framework/aspnet:4.5.2`. The site listens on port 80 (IIS) and the health endpoint is `GET /health`.

## 1. What was changed for the container

| Topic | Change |
|---|---|
| Session state (rule cz-dotnet-0022) | `Web.config` now sets `<sessionState mode="Custom">` with `Microsoft.Web.Redis.RedisSessionStateProvider` (NuGet `Microsoft.Web.RedisSessionStateProvider` 3.0.2 and `StackExchange.Redis.StrongName` 1.2.6). The connection string is read from `REDIS_CONNECTION_STRING` by `DBProject.DAL.RedisSessionSettings`. The `Session["..."]` calls in the pages are unchanged, they now go to Redis (Memorystore). |
| Configuration (rule cz-dotnet-0055) | `myDAL` reads the SQL connection string from `ConnectionStrings__sqlCon1` and falls back to the `sqlCon1` entry of `Web.config`. |
| Dockerfile (rules cz-dotnet-1039, cz-dotnet-1040) | Multi-stage `Dockerfile` and `.dockerignore`. |
| Health check | `GET /health` answers `{"status":"Healthy"}` (`DBProject.Health.HealthHandler`, registered in `Web.config`). It uses neither the session nor the database. |

## 2. Prerequisites and system requirements

- A GCP project with billing, and the APIs `container.googleapis.com` and `artifactregistry.googleapis.com` enabled.
- The `gcloud` CLI, `kubectl` (and the `gke-gcloud-auth-plugin`), and Docker Desktop in **Windows-container mode** on a Windows host to build the image (a Windows Server container image cannot be built on Linux or macOS).
- The host OS version must match the image. The build image is Windows Server 2022 (LTSC 2022); the runtime tag `aspnet:4.5.2` is the one the job names, check that its Windows version is the one of your GKE Windows nodes (`WINDOWS_LTSC_CONTAINERD` is Windows Server 2022 on current GKE versions, 2019 on older ones) and change the tags in the `Dockerfile` if they differ.
- Licensing: Windows Server container images are subject to the Microsoft licence terms for Windows containers, and GKE Windows node pools carry a Windows Server licence cost.
- An external SQL Server (database `DBProject`, schema in `Hospital_mgmt_MSSQL.sql`) and a Memorystore for Redis instance in the same VPC as the cluster. Neither is created by these files.
- A GKE **Standard** cluster with a Windows node pool: GKE Autopilot does not run Windows containers.
- Disk: Windows images are several GB; give the Windows nodes at least 100 GB of boot disk.

## 3. Local setup with Docker Compose

```powershell
# PowerShell on a Windows host with Docker in Windows-container mode
$env:ConnectionStrings__sqlCon1 = "Data Source=<host>;Initial Catalog=DBProject;User Id=<user>;Password=<password>"
$env:REDIS_CONNECTION_STRING = "<host>:6379,password=<password>,ssl=false"
docker compose up --build
```

The site is then at `http://localhost:8080/` and the health endpoint at `http://localhost:8080/health`. The compose file holds only the application (service `hospitalmanagwithblockegcp`); SQL Server and Redis are reached through the two variables above, and compose stops with an error if one is not set. Volumes: `app-logs` (IIS logs) and `app-data` (`App_Data`). Use SQL authentication in the connection string: `Integrated Security=True` (the `Web.config` default) needs a domain identity the container does not have.

## 4. Build and push

Run both scripts from the repository root.

- `scripts/build-push.sh` (Git Bash or any bash on the Windows host) or `scripts\build-push.bat`.
- They ask for the registry (1 Google Artifact Registry, 2 Docker Hub), the registry details and `IMAGE_TAG` (empty means `latest`), build with `docker build -f Dockerfile -t <image> .`, log in (`gcloud auth configure-docker <region>-docker.pkg.dev` for Artifact Registry) and push.
- Create the Artifact Registry repository first: `gcloud artifacts repositories create <repo> --repository-format=docker --location=<region>`.
- Grant the GKE node service account `roles/artifactregistry.reader` on the repository.

## 5. GKE: cluster setup and kubectl configuration

```bash
gcloud container clusters create hospital-cluster --zone us-central1-a --num-nodes 2 --enable-ip-alias
gcloud container node-pools create windows-pool --cluster hospital-cluster --zone us-central1-a \
  --image-type WINDOWS_LTSC_CONTAINERD --machine-type n2-standard-4 --num-nodes 2
gcloud container clusters get-credentials hospital-cluster --zone us-central1-a --project <project>
kubectl cluster-info
```

The Linux node pool runs the GKE system pods, the Windows pool runs the application. Windows nodes carry the taint `node.kubernetes.io/os=windows:NoSchedule`, which the deployment tolerates.

## 6. Deploy

`scripts/deploy-image.sh` or `scripts\deploy-image.bat` (from the repository root) ask for the GCP project ID, the zone, the cluster name and the image URI, and for the two secret values (hidden input). They then:

1. run `gcloud container clusters get-credentials <cluster> --zone <zone> --project <project>` and `kubectl cluster-info`;
2. apply `kubernetes/namespace.yaml`;
3. create the Secret `hospitalmanagwithblockegcp-secrets` with `kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`;
4. replace `"{{IMAGE_URI}}"` in `kubernetes/deployment.yaml` (the file is restored afterwards, so the placeholder is there for the next run);
5. apply `deployment.yaml`, `service.yaml`, `ingress.yaml`, wait with `kubectl rollout status deployment/hospitalmanagwithblockegcp -n hospitalmanagwithblockegcp` and show `kubectl get pods,svc,ingress -n hospitalmanagwithblockegcp` and the ingress address.

### The manifests

- `namespace.yaml`: the namespace `hospitalmanagwithblockegcp`, label `name`.
- `deployment.yaml`: 2 replicas; `nodeSelector kubernetes.io/os: windows` and the Windows toleration; container port 80; env `ConnectionStrings__sqlCon1` and `REDIS_CONNECTION_STRING` from the Secret (never plain values); requests 250m CPU / 512Mi, limits 500m / 1Gi; liveness and readiness probes `httpGet /health` on port 80 (initial delays of 60 s and 30 s: IIS and the first ASP.NET compilation are slow to start). 512Mi is small for IIS on Windows: raise it if pods are restarted with OOM.
- `service.yaml`: `hospitalmanagwithblockegcp-service`, ClusterIP, port 80 to 80.
- `ingress.yaml`: `hospitalmanagwithblockegcp-ingress`, class `gce` (GKE Ingress Controller), host `hospitalmanagwithblockegcp.example.com`, path `/` Prefix to the service. Replace the host with your DNS name. The GCE load balancer health check uses the readiness probe path `/health`.

### Limits of Windows containers on Kubernetes

Windows containers run only on Windows nodes; the images are large (slow first pull and node start); no privileged containers, no Linux-only features, fewer pods per node; Windows nodes are upgraded on their own schedule; GKE Autopilot is not supported; the Windows node OS version must match the image.

## 7. Configuration management and environment variables

| Variable | Used by | Where it comes from |
|---|---|---|
| `ConnectionStrings__sqlCon1` | `myDAL` (SQL Server connection string) | Secret key `ConnectionStrings__sqlCon1` |
| `REDIS_CONNECTION_STRING` | Redis session provider | Secret key `REDIS_CONNECTION_STRING` |
| `ASPNETCORE_ENVIRONMENT` | `Production` (set by the image, kept for tooling; .NET Framework does not read it) | Dockerfile / manifest |

IIS passes the container environment variables to the application pool through ServiceMonitor, the entry point of the base image. Non-secret settings can go in a ConfigMap referenced with `envFrom`. The `Web.Debug.config` and `Web.Release.config` transforms are not applied in the image: all environment-specific values come from the environment. Application Insights has no instrumentation key in `ApplicationInsights.config`; set one there or through a ConfigMap-mounted file if you use it.

## 8. Security considerations and best practices

- Credentials only in the Kubernetes Secret (or sync them from GCP Secret Manager with the External Secrets Operator or the Secret Manager CSI add-on and Workload Identity); never in the image, in `Web.config` or in the manifests. The scripts read them without echo.
- Use SQL logins with minimum rights; the stored procedures already use parameters.
- Memorystore for Redis is reachable only inside the VPC; enable AUTH and in-transit encryption and put them in `REDIS_CONNECTION_STRING` (`ssl=true,password=...`). Use the Standard tier for session state in production.
- The login stores the user id in the session: use HTTPS on the load balancer (a Google-managed certificate on the Ingress) and set `requireSSL` on the session cookie when TLS is in place.
- Turn `debug="true"` off in `Web.config` for production.
- Windows images need regular patching: rebuild on the newest base image.
- Restrict access to the cluster with IAM and use a private cluster and network policies where possible.

## 9. Troubleshooting

**Pods fail or stay Pending**
- `kubectl describe pod -n hospitalmanagwithblockegcp <pod>`: `Pending` with a node selector message means there is no Windows node (or the toleration is missing); `ImagePullBackOff` means the node service account lacks `roles/artifactregistry.reader` or the URI is wrong; image/OS version mismatch shows as a "hcs" or "incompatible" error.
- `kubectl logs <pod>` and the IIS logs in `C:\inetpub\logs\LogFiles`.
- 500 errors at login mean the SQL connection string or Redis are wrong or unreachable: check `ConnectionStrings__sqlCon1` and `REDIS_CONNECTION_STRING` in the Secret and the VPC reachability from the nodes. A missing `REDIS_CONNECTION_STRING` makes every page that uses the session fail.

**Service**
- `kubectl get endpoints -n hospitalmanagwithblockegcp`: no endpoints means no pod is ready; the readiness probe on `/health` must answer 200.
- `kubectl port-forward svc/hospitalmanagwithblockegcp-service 8080:80 -n hospitalmanagwithblockegcp` to test without the ingress.

**Ingress**
- `kubectl describe ingress hospitalmanagwithblockegcp-ingress -n hospitalmanagwithblockegcp`; the GCE load balancer needs several minutes and marks backends unhealthy until the health check passes; the host rule needs a DNS record for the host.
- A 502 from the load balancer: check the firewall allows the Google health-check ranges (130.211.0.0/22 and 35.191.0.0/16) to the nodes.

## 10. Scaling and management

```bash
kubectl scale deployment/hospitalmanagwithblockegcp --replicas=4 -n hospitalmanagwithblockegcp
kubectl autoscale deployment/hospitalmanagwithblockegcp --cpu-percent=70 --min=2 --max=10 -n hospitalmanagwithblockegcp   # HPA
kubectl set image deployment/hospitalmanagwithblockegcp hospitalmanagwithblockegcp=<new image URI> -n hospitalmanagwithblockegcp   # rolling update
kubectl rollout status deployment/hospitalmanagwithblockegcp -n hospitalmanagwithblockegcp
kubectl rollout undo deployment/hospitalmanagwithblockegcp -n hospitalmanagwithblockegcp   # rollback
```

Sessions live in Redis, so replicas can be added, rolled and restarted without losing logins. Scale the Windows node pool with `gcloud container clusters resize` or enable its autoscaler.

## 11. .NET notes

- Runtime: IIS and ASP.NET 4.x, application pool settings are the base image's; tune them with `appcmd` in a Dockerfile `RUN` if needed. Kestrel and `ASPNETCORE_*` settings do not apply to .NET Framework. The garbage collector uses the container memory limit; server GC settings go in `Web.config` (`<gcServer enabled="true"/>` under `<runtime>`) if CPU limits are raised.
- Monitoring: Application Insights is already in the project (`ApplicationInsights.config`); add the instrumentation key to use it. IIS logs are on the `app-logs` volume locally; in the cluster collect them through GKE logging.
- Security: Windows containers run IIS as the container administrator account and not as a non-root user; protect the node and namespace accordingly. Add HTTPS redirection and security headers (`X-Content-Type-Options`, `X-Frame-Options`, `Strict-Transport-Security`) in `Web.config` `<system.webServer><httpProtocol><customHeaders>`; authentication here is the application's own login page; set the CORS policy only if another site calls the application; for data protection, set a fixed `machineKey` (from a Secret) if ViewState must be valid across the replicas.
- The build compiles with `Microsoft.Net.Compilers` 1.0.0 (C# 6). The SDK 4.8 image must carry the .NET 4.5.2 reference assemblies; if the image build fails with a missing targeting pack, install the 4.5.2 targeting pack in the build stage.
- The application's own work does not end after start-up: it is a web site, and IIS keeps the process running.
