#!/bin/bash
# Builds the HospitalManagWithBlocker image and pushes it to Azure ACR or Docker Hub.
# Run from the repository root: ./scripts/build-push.sh
# Windows container image: run it on a Windows host with Docker in Windows containers mode.
set -e
set -o pipefail

PROJECT_NAME="HospitalManagWithBlocker"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=== Build and push of $IMAGE_NAME ==="
echo "Select the registry:"
echo "  1. Azure Container Registry (ACR)"
echo "  2. Docker Hub"
read -r -p "Enter 1 or 2: " REGISTRY_CHOICE

case "$REGISTRY_CHOICE" in
  1)
    read -r -p "Enter the ACR name (without .azurecr.io): " ACR_NAME
    if [ -z "$ACR_NAME" ]; then
      echo "ACR name is required"
      exit 1
    fi
    REGISTRY="${ACR_NAME}.azurecr.io"
    REPO="$IMAGE_NAME"
    ;;
  2)
    read -r -p "Enter the Docker Hub username: " DOCKER_USERNAME
    read -r -s -p "Enter the Docker Hub password or access token: " DOCKER_PASSWORD
    echo ""
    if [ -z "$DOCKER_USERNAME" ] || [ -z "$DOCKER_PASSWORD" ]; then
      echo "Docker Hub username and password are required"
      exit 1
    fi
    REGISTRY="docker.io"
    REPO="${DOCKER_USERNAME}/${IMAGE_NAME}"
    ;;
  *)
    echo "Invalid choice: $REGISTRY_CHOICE"
    exit 1
    ;;
esac

read -r -p "Enter IMAGE_TAG (press Enter for latest): " IMAGE_TAG
IMAGE_TAG=$(echo "$IMAGE_TAG" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-' | sed 's/^-*//;s/-*$//')
if [ -z "$IMAGE_TAG" ]; then
  IMAGE_TAG="latest"
fi

FULL_IMAGE_NAME="${REGISTRY}/${REPO}:${IMAGE_TAG}"
echo "Image: $FULL_IMAGE_NAME"

echo "Step 1/3: building the image..."
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .
echo "Build finished."

echo "Step 2/3: logging in to the registry..."
if [ "$REGISTRY_CHOICE" = "1" ]; then
  az acr login --name "$ACR_NAME"
else
  echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
fi
echo "Login finished."

echo "Step 3/3: pushing the image..."
docker push "$FULL_IMAGE_NAME"
echo "Push finished."

echo "Done. Image pushed: $FULL_IMAGE_NAME"
echo "Next: ./scripts/deploy-image.sh (use $FULL_IMAGE_NAME as the image URI)"
