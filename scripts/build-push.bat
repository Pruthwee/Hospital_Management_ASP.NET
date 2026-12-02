@echo off
setlocal enabledelayedexpansion
rem Builds the HospitalManagWithBlocker image and pushes it to Azure ACR or Docker Hub.
rem Run from the repository root: scripts\build-push.bat

set "PROJECT_NAME=HospitalManagWithBlocker"
set "TMP_OUT=%TEMP%\hmwb-build-push.txt"

powershell -NoProfile -Command "('!PROJECT_NAME!'.ToLower() -replace '[^a-z0-9]+','-').Trim('-')" > "!TMP_OUT!"
set /p IMAGE_NAME=<"!TMP_OUT!"
if "!IMAGE_NAME!"=="" set "IMAGE_NAME=hospitalmanagwithblocker"

echo === Build and push of !IMAGE_NAME! ===
echo Select the registry
echo   1. Azure Container Registry (ACR)
echo   2. Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" (
    set /p ACR_NAME="Enter the ACR name (without .azurecr.io): "
    if "!ACR_NAME!"=="" (
        echo ACR name is required
        exit /b 1
    )
    set "REGISTRY=!ACR_NAME!.azurecr.io"
    set "REPO=!IMAGE_NAME!"
) else if "!REGISTRY_CHOICE!"=="2" (
    set /p DOCKER_USERNAME="Enter the Docker Hub username: "
    set /p DOCKER_PASSWORD="Enter the Docker Hub password or access token: "
    if "!DOCKER_USERNAME!"=="" (
        echo Docker Hub username is required
        exit /b 1
    )
    set "REGISTRY=docker.io"
    set "REPO=!DOCKER_USERNAME!/!IMAGE_NAME!"
) else (
    echo Invalid choice
    exit /b 1
)

set /p IMAGE_TAG="Enter IMAGE_TAG (press Enter for latest): "
set "RAW_TAG=!IMAGE_TAG!"
set "FULL_REPO=!REGISTRY!/!REPO!"
powershell -NoProfile -Command "$t=('!RAW_TAG!'.ToLower() -replace '[^a-z0-9._-]+','-').Trim('-'); if ($t -eq '') { $t='latest' }; '!FULL_REPO!' + ':' + $t" > "!TMP_OUT!"
set /p FULL_IMAGE_NAME=<"!TMP_OUT!"
del "!TMP_OUT!" 2>nul
if "!FULL_IMAGE_NAME!"=="" (
    echo Could not build the image name
    exit /b 1
)
echo Image !FULL_IMAGE_NAME!

echo Step 1 of 3 - building the image
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
    echo Docker build failed
    exit /b 1
)

echo Step 2 of 3 - logging in to the registry
if "!REGISTRY_CHOICE!"=="1" (
    az acr login --name !ACR_NAME!
    if !ERRORLEVEL! neq 0 (
        echo ACR login failed
        exit /b 1
    )
) else (
    echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
    if !ERRORLEVEL! neq 0 (
        echo Docker Hub login failed
        exit /b 1
    )
)

echo Step 3 of 3 - pushing the image
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (
    echo Docker push failed
    exit /b 1
)

echo Done. Image pushed !FULL_IMAGE_NAME!
echo Next run scripts\deploy-image.bat and use this image as the image URI
endlocal
