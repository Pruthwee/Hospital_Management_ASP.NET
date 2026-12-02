@echo off & setlocal enabledelayedexpansion
rem Builds the HospitalManagementWithBlocker Windows container image and pushes it to AWS ECR or Docker Hub.
rem Run from the repository root, scripts\build-push.bat
rem A Windows container image needs Docker in Windows containers mode.

set "PROJECT_NAME=HospitalManagementWithBlocker"
set "WORK_FILE=%TEMP%\build-push-value.txt"
powershell -NoProfile -Command "('!PROJECT_NAME!'.ToLower() -replace '[^a-z0-9]+','-').Trim('-')" > "!WORK_FILE!"
set /p IMAGE_NAME=<"!WORK_FILE!"

echo === Build and push !IMAGE_NAME! ===
echo Select the registry
echo   1. AWS ECR
echo   2. Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" (
  set /p AWS_REGION="Enter the AWS region (for example us-east-1): "
  set /p AWS_ACCOUNT_ID="Enter the AWS account ID: "
  set /p ECR_REPO="Enter the ECR repository name or press Enter for the default: "
  if "!ECR_REPO!"=="" set "ECR_REPO=!IMAGE_NAME!"
  set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
) else if "!REGISTRY_CHOICE!"=="2" (
  set /p DOCKER_USERNAME="Enter the Docker Hub username: "
  set /p DOCKER_PASSWORD="Enter the Docker Hub password or access token: "
  set /p DOCKER_REPO="Enter the Docker Hub repository name or press Enter for the default: "
  if "!DOCKER_REPO!"=="" set "DOCKER_REPO=!IMAGE_NAME!"
) else (
  echo Invalid choice, enter 1 or 2
  exit /b 1
)

set /p IMAGE_TAG="Enter IMAGE_TAG (press Enter for latest): "
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"
powershell -NoProfile -Command "$t = ('!IMAGE_TAG!'.ToLower() -replace '[^a-z0-9._-]+','-').Trim('-'); if ($t -eq '') { $t = 'latest' }; $t" > "!WORK_FILE!"
set /p IMAGE_TAG=<"!WORK_FILE!"

if "!REGISTRY_CHOICE!"=="1" (
  set "IMAGE_BASE=!REGISTRY_URL!/!ECR_REPO!"
) else (
  set "IMAGE_BASE=!DOCKER_USERNAME!/!DOCKER_REPO!"
)
powershell -NoProfile -Command "'!IMAGE_BASE!' + [char]58 + '!IMAGE_TAG!'" > "!WORK_FILE!"
set /p FULL_IMAGE_NAME=<"!WORK_FILE!"
del "!WORK_FILE!" >nul 2>&1

echo Building the image !FULL_IMAGE_NAME!
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
echo Build finished

if "!REGISTRY_CHOICE!"=="1" (
  echo Logging in to AWS ECR
  aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
  if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
  aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
  if !ERRORLEVEL! neq 0 (echo Creating ECR repository... & aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!)
) else (
  echo Logging in to Docker Hub
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (echo Docker Hub login failed & exit /b 1)
)

echo Pushing !FULL_IMAGE_NAME!
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)

echo Done, the image is pushed as !FULL_IMAGE_NAME!
echo Deploy it with scripts\deploy-image.bat and enter this image URI when asked
endlocal
