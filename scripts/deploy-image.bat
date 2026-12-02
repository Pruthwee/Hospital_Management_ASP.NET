@echo off
setlocal enabledelayedexpansion
rem Deploys the pushed HospitalManagWithBlockeGcp image to a GKE cluster with kubectl.
rem Run it from the repository root, scripts\deploy-image.bat

set "APP_NAME=hospitalmanagwithblockegcp"
set "NAMESPACE=hospitalmanagwithblockegcp"
set "SECRET_NAME=!APP_NAME!-secrets"
set "WORK_DIR=%TEMP%\hospitalmanagwithblockegcp-deploy"

where gcloud >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR gcloud is not installed
  exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR kubectl is not installed
  exit /b 1
)

echo === Deploy !APP_NAME! to GCP GKE ===
set /p GCP_PROJECT="Enter the GCP project ID: "
set /p GCP_ZONE="Enter the GKE zone, for example us-central1-a: "
set /p CLUSTER_NAME="Enter the GKE cluster name: "
set /p IMAGE_URI="Enter the image URI, the registry path with its tag: "

if "!GCP_PROJECT!"=="" (
  echo ERROR the project ID is required
  exit /b 1
)
if "!GCP_ZONE!"=="" (
  echo ERROR the zone is required
  exit /b 1
)
if "!CLUSTER_NAME!"=="" (
  echo ERROR the cluster name is required
  exit /b 1
)
if "!IMAGE_URI!"=="" (
  echo ERROR the image URI is required
  exit /b 1
)

if not exist "!WORK_DIR!" mkdir "!WORK_DIR!"

rem Both variables hold credentials, they are read without echo and go into the Kubernetes Secret
set "SQL_CONNECTION_STRING="
powershell -NoProfile -Command "$s = Read-Host 'Enter value for ConnectionStrings__sqlCon1, the SQL Server connection string' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!WORK_DIR!\sql.txt"
set /p SQL_CONNECTION_STRING=<"!WORK_DIR!\sql.txt"
set "REDIS_CONNECTION_STRING="
powershell -NoProfile -Command "$s = Read-Host 'Enter value for REDIS_CONNECTION_STRING, the Redis session store' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!WORK_DIR!\redis.txt"
set /p REDIS_CONNECTION_STRING=<"!WORK_DIR!\redis.txt"
del "!WORK_DIR!\sql.txt" "!WORK_DIR!\redis.txt" >nul 2>&1
if "!SQL_CONNECTION_STRING!"=="" (
  echo ERROR both connection strings are required
  exit /b 1
)
if "!REDIS_CONNECTION_STRING!"=="" (
  echo ERROR both connection strings are required
  exit /b 1
)

echo Configuring kubectl for the cluster !CLUSTER_NAME!
gcloud container clusters get-credentials !CLUSTER_NAME! --zone !GCP_ZONE! --project !GCP_PROJECT!
if !ERRORLEVEL! neq 0 (
  echo ERROR gcloud could not get the credentials of the cluster, check the cluster name, zone, project and your login
  exit /b 1
)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
  echo ERROR kubectl cannot reach the cluster
  exit /b 1
)

echo Applying the namespace
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 goto :failed

echo Creating the Secret !SECRET_NAME!
kubectl create secret generic !SECRET_NAME! -n !NAMESPACE! --from-literal=ConnectionStrings__sqlCon1="!SQL_CONNECTION_STRING!" --from-literal=REDIS_CONNECTION_STRING="!REDIS_CONNECTION_STRING!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 goto :failed

echo Filling in the placeholders of kubernetes\deployment.yaml
copy /y kubernetes\deployment.yaml "!WORK_DIR!\deployment.yaml.orig" >nul
powershell -NoProfile -Command "(Get-Content -Raw 'kubernetes\deployment.yaml').Replace('{{IMAGE_URI}}', $env:IMAGE_URI) | Set-Content -NoNewline 'kubernetes\deployment.yaml'"
if !ERRORLEVEL! neq 0 goto :failed

echo Applying the Kubernetes manifests
kubectl apply -f kubernetes\deployment.yaml
set "DEPLOY_RESULT=!ERRORLEVEL!"
copy /y "!WORK_DIR!\deployment.yaml.orig" kubernetes\deployment.yaml >nul
if !DEPLOY_RESULT! neq 0 goto :failed
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 goto :failed
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 goto :failed

echo Waiting for the rollout, Windows images are large and the first pull can take several minutes
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=900s
if !ERRORLEVEL! neq 0 goto :failed

echo === Deployed resources ===
kubectl get pods,svc,ingress -n !NAMESPACE!

set "INGRESS_IP="
kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o jsonpath="{.status.loadBalancer.ingress[0].ip}" > "!WORK_DIR!\ip.txt" 2>nul
set /p INGRESS_IP=<"!WORK_DIR!\ip.txt"
if defined INGRESS_IP (
  echo Application URL is http on address !INGRESS_IP! port 80
) else (
  echo The ingress has no address yet, the GKE load balancer takes a few minutes
  echo Check with kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE!
  echo Application host once ready !APP_NAME!.example.com, point its DNS to the ingress address
)
rmdir /s /q "!WORK_DIR!" >nul 2>&1
echo To roll back run kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
endlocal
exit /b 0

:failed
echo The deployment failed
echo To go back to the previous version run kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
echo To look at the cause run kubectl describe pods -n !NAMESPACE!
if exist "!WORK_DIR!\deployment.yaml.orig" copy /y "!WORK_DIR!\deployment.yaml.orig" kubernetes\deployment.yaml >nul
exit /b 1
