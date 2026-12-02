@echo off
setlocal enabledelayedexpansion
rem Deploys the HospitalManagWithBlocker image to Azure AKS (Windows node pool) with kubectl.
rem Run from the repository root: scripts\deploy-image.bat

set "APP_NAME=hospitalmanagwithblocker"
set "NAMESPACE=hospitalmanagwithblocker"
set "TMP_OUT=%TEMP%\hmwb-deploy.txt"

echo === Deployment of !APP_NAME! to Azure AKS ===

where az >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo The Azure CLI az is required
    exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo kubectl is required
    exit /b 1
)

set /p RESOURCE_GROUP="Enter the Azure resource group: "
set /p CLUSTER_NAME="Enter the AKS cluster name: "
set /p IMAGE_URI="Enter the image URI (registry/repository and tag): "

if "!RESOURCE_GROUP!"=="" (
    echo Resource group is required
    exit /b 1
)
if "!CLUSTER_NAME!"=="" (
    echo Cluster name is required
    exit /b 1
)
if "!IMAGE_URI!"=="" (
    echo Image URI is required
    exit /b 1
)

rem Credentials are read without echo through PowerShell and stored in the Kubernetes Secret
powershell -NoProfile -Command "$s = Read-Host 'Enter value for REDIS_CONNECTION_STRING (Azure Cache for Redis connection string)' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!TMP_OUT!"
set /p REDIS_CONNECTION_STRING=<"!TMP_OUT!"
powershell -NoProfile -Command "$s = Read-Host 'Enter value for ConnectionStrings__sqlCon1 (SQL Server connection string)' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!TMP_OUT!"
set /p SQL_CONNECTION_STRING=<"!TMP_OUT!"
del "!TMP_OUT!" 2>nul

if "!REDIS_CONNECTION_STRING!"=="" (
    echo REDIS_CONNECTION_STRING is required
    exit /b 1
)
if "!SQL_CONNECTION_STRING!"=="" (
    echo ConnectionStrings__sqlCon1 is required
    exit /b 1
)

echo Configuring kubectl for the AKS cluster
az aks get-credentials --resource-group !RESOURCE_GROUP! --name !CLUSTER_NAME! --overwrite-existing
if !ERRORLEVEL! neq 0 (
    echo az aks get-credentials failed. Check az login, the resource group and the cluster name
    exit /b 1
)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo kubectl cannot reach the cluster
    exit /b 1
)

echo Preparing the manifests
copy /y kubernetes\deployment.yaml kubernetes\deployment.yaml.orig >nul
powershell -NoProfile -Command "(Get-Content -Raw 'kubernetes\deployment.yaml').Replace('{{IMAGE_URI}}', '!IMAGE_URI!').Replace('{{NAMESPACE}}', '!NAMESPACE!') | Set-Content -NoNewline 'kubernetes\deployment.yaml'"
if !ERRORLEVEL! neq 0 (
    echo Replacing the placeholders failed
    move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul
    exit /b 1
)

echo Applying the namespace
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Applying namespace.yaml failed
    move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul
    exit /b 1
)

echo Creating the Secret !APP_NAME!-secrets
kubectl create secret generic !APP_NAME!-secrets -n !NAMESPACE! "--from-literal=REDIS_CONNECTION_STRING=!REDIS_CONNECTION_STRING!" "--from-literal=ConnectionStrings__sqlCon1=!SQL_CONNECTION_STRING!" --dry-run=client -o yaml > "!TMP_OUT!"
if !ERRORLEVEL! neq 0 (
    echo Creating the Secret failed
    del "!TMP_OUT!" 2>nul
    move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul
    exit /b 1
)
kubectl apply -f "!TMP_OUT!"
set "SECRET_STATUS=!ERRORLEVEL!"
del "!TMP_OUT!" 2>nul
if !SECRET_STATUS! neq 0 (
    echo Applying the Secret failed
    move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul
    exit /b 1
)

echo Applying the deployment, service and ingress
kubectl apply -f kubernetes\deployment.yaml
set "DEPLOY_STATUS=!ERRORLEVEL!"
move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul
if !DEPLOY_STATUS! neq 0 (
    echo Applying deployment.yaml failed
    exit /b 1
)
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
    echo Applying service.yaml failed
    exit /b 1
)
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Applying ingress.yaml failed
    exit /b 1
)

echo Waiting for the rollout. Windows images can take several minutes to pull
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=900s
if !ERRORLEVEL! neq 0 (
    echo Rollout failed. Diagnose with kubectl describe pods -n !NAMESPACE!
    echo Roll back with kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
    exit /b 1
)

kubectl get pods,svc,ingress -n !NAMESPACE!
echo Application URL - see the ingress address above, host !APP_NAME!.example.com, health check at /health
echo To roll back a bad release run kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
echo Deployment finished
endlocal
