@echo off & setlocal enabledelayedexpansion
rem Deploys the pushed HospitalManagementWithBlocker image to AWS EKS (Windows node group) with kubectl.
rem Run from the repository root, scripts\deploy-image.bat

set "APP_NAME=hospital-management-with-blocker"
set "NAMESPACE=!APP_NAME!"
set "SECRET_NAME=!APP_NAME!-secrets"
set "WORK_FILE=%TEMP%\deploy-image-value.txt"

echo === Deploying !APP_NAME! to AWS EKS ===

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (echo ERROR the AWS CLI is not installed or not on the PATH & exit /b 1)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (echo ERROR kubectl is not installed or not on the PATH & exit /b 1)

set /p AWS_REGION="Enter the AWS region (for example us-east-1): "
set /p CLUSTER_NAME="Enter the EKS cluster name: "
set /p IMAGE_URI="Enter the full image URI with registry and tag: "

if "!AWS_REGION!"=="" (echo ERROR the region is required & exit /b 1)
if "!CLUSTER_NAME!"=="" (echo ERROR the cluster name is required & exit /b 1)
if "!IMAGE_URI!"=="" (echo ERROR the image URI is required & exit /b 1)

rem Credentials are read without echo by PowerShell and go to the Kubernetes Secret
powershell -NoProfile -Command "$s = Read-Host 'Enter value for ConnectionStrings__sqlCon1, the SQL Server connection string' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!WORK_FILE!"
set /p SQL_CONNECTION_STRING=<"!WORK_FILE!"
powershell -NoProfile -Command "$s = Read-Host 'Enter value for REDIS_CONNECTION_STRING, the ElastiCache Redis connection string' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!WORK_FILE!"
set /p REDIS_CONNECTION_STRING=<"!WORK_FILE!"
del "!WORK_FILE!" >nul 2>&1
if "!SQL_CONNECTION_STRING!"=="" (echo ERROR ConnectionStrings__sqlCon1 is required & exit /b 1)
if "!REDIS_CONNECTION_STRING!"=="" (echo ERROR REDIS_CONNECTION_STRING is required & exit /b 1)

echo Configuring kubectl for the cluster !CLUSTER_NAME!
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo ERROR aws eks update-kubeconfig failed, check the region, the cluster name and your AWS credentials & exit /b 1)
kubectl cluster-info
if !ERRORLEVEL! neq 0 exit /b 1

rem Keep the placeholders of the manifest for the next run, the original is restored at the end
copy /y kubernetes\deployment.yaml kubernetes\deployment.yaml.orig >nul
powershell -NoProfile -Command "$f = 'kubernetes\deployment.yaml'; (Get-Content -Raw $f).Replace('{{IMAGE_URI}}', '!IMAGE_URI!').Replace('{{NAMESPACE}}', '!NAMESPACE!') | Set-Content -NoNewline $f"
if !ERRORLEVEL! neq 0 (echo ERROR could not fill in the placeholders & goto :restore_fail)

echo Applying the namespace
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (echo ERROR could not apply namespace.yaml & goto :restore_fail)

echo Creating the Secret !SECRET_NAME!
kubectl create secret generic !SECRET_NAME! -n !NAMESPACE! "--from-literal=ConnectionStrings__sqlCon1=!SQL_CONNECTION_STRING!" "--from-literal=REDIS_CONNECTION_STRING=!REDIS_CONNECTION_STRING!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (echo ERROR could not create the Secret & goto :restore_fail)

echo Applying the deployment, the service and the ingress
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (echo ERROR could not apply deployment.yaml & goto :restore_fail)
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (echo ERROR could not apply service.yaml & goto :restore_fail)
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (echo ERROR could not apply ingress.yaml & goto :restore_fail)

move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul

echo Waiting for the rollout, Windows images are large and the first pull can take several minutes
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=900s
if !ERRORLEVEL! neq 0 (
  echo ERROR the rollout failed
  echo Inspect with kubectl describe pods -n !NAMESPACE!
  echo Roll back with kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
  exit /b 1
)

kubectl get pods,svc,ingress -n !NAMESPACE!

kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o jsonpath="{.status.loadBalancer.ingress[0].hostname}" > "!WORK_FILE!" 2>nul
set "INGRESS_HOST="
set /p INGRESS_HOST=<"!WORK_FILE!"
del "!WORK_FILE!" >nul 2>&1
if not "!INGRESS_HOST!"=="" (
  echo Application URL is http://!INGRESS_HOST!/SignUp.aspx
) else (
  echo The load balancer address is not ready yet, run kubectl get ingress -n !NAMESPACE!
)

echo To roll back to the previous version run kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
endlocal
exit /b 0

:restore_fail
move /y kubernetes\deployment.yaml.orig kubernetes\deployment.yaml >nul
echo Deployment failed, to remove it run kubectl delete namespace !NAMESPACE!
endlocal
exit /b 1
