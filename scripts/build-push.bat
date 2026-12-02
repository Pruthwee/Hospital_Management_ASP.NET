@echo off
setlocal enabledelayedexpansion
rem Builds the HospitalManagWithBlockeGcp image and pushes it to Google Artifact Registry or Docker Hub.
rem Run it from the repository root, with Docker in Windows-container mode.

set "PROJECT_NAME=HospitalManagWithBlockeGcp"
set "WORK_FILE=%TEMP%\hospital-build-push.txt"

where docker >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR docker is not installed
  exit /b 1
)

rem The colon between the image name and its tag comes from PowerShell
set "TAG_SEP="
powershell -NoProfile -Command "[string][char]58" > "!WORK_FILE!"
set /p TAG_SEP=<"!WORK_FILE!"

set "IMAGE_NAME="
powershell -NoProfile -Command "('!PROJECT_NAME!'.ToLower() -replace '[^a-z0-9]+','-').Trim('-')" > "!WORK_FILE!"
set /p IMAGE_NAME=<"!WORK_FILE!"

echo === Build and push !IMAGE_NAME! ===
echo Choose the registry
echo   1 Google Artifact Registry
echo   2 Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" (
  where gcloud >nul 2>&1
  if !ERRORLEVEL! neq 0 (
    echo ERROR gcloud is not installed
    exit /b 1
  )
  set /p GCP_PROJECT="Enter the GCP project ID: "
  set /p GCP_REGION="Enter the Artifact Registry region, for example us-central1: "
  set /p GCP_REPOSITORY="Enter the Artifact Registry repository name: "
) else if "!REGISTRY_CHOICE!"=="2" (
  set /p DOCKER_USERNAME="Enter your Docker Hub username: "
  set /p DOCKER_PASSWORD="Enter your Docker Hub password or access token: "
) else (
  echo ERROR choose 1 or 2
  exit /b 1
)

set "IMAGE_TAG="
set /p IMAGE_TAG="Enter IMAGE_TAG, press Enter for latest: "
if not defined IMAGE_TAG set "IMAGE_TAG=latest"
powershell -NoProfile -Command "('!IMAGE_TAG!' -replace '[^A-Za-z0-9_.-]+','-').Trim('-')" > "!WORK_FILE!"
set "IMAGE_TAG="
set /p IMAGE_TAG=<"!WORK_FILE!"
if not defined IMAGE_TAG set "IMAGE_TAG=latest"

if "!REGISTRY_CHOICE!"=="1" (
  set "FULL_IMAGE_NAME=!GCP_REGION!-docker.pkg.dev/!GCP_PROJECT!/!GCP_REPOSITORY!/!IMAGE_NAME!!TAG_SEP!!IMAGE_TAG!"
) else (
  set "DOCKER_USER_LC="
  powershell -NoProfile -Command "'!DOCKER_USERNAME!'.ToLower()" > "!WORK_FILE!"
  set /p DOCKER_USER_LC=<"!WORK_FILE!"
  set "FULL_IMAGE_NAME=!DOCKER_USER_LC!/!IMAGE_NAME!!TAG_SEP!!IMAGE_TAG!"
)
del "!WORK_FILE!" >nul 2>&1

echo Building !FULL_IMAGE_NAME!
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
  echo Docker build failed
  exit /b 1
)
echo Build finished

if "!REGISTRY_CHOICE!"=="1" (
  echo Logging in to Google Cloud
  gcloud auth login
  if !ERRORLEVEL! neq 0 (
    echo gcloud login failed
    exit /b 1
  )
  gcloud config set project !GCP_PROJECT!
  if !ERRORLEVEL! neq 0 (
    echo Setting the GCP project failed
    exit /b 1
  )
  gcloud auth configure-docker !GCP_REGION!-docker.pkg.dev
  if !ERRORLEVEL! neq 0 (
    echo Artifact Registry login failed
    exit /b 1
  )
) else (
  echo Logging in to Docker Hub
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (
    echo Docker Hub login failed
    exit /b 1
  )
)

echo Pushing !FULL_IMAGE_NAME!
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (
  echo Docker push failed
  exit /b 1
)

echo Done. Image pushed !FULL_IMAGE_NAME!
echo Use this image URI with scripts\deploy-image.bat
endlocal
