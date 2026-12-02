#!/bin/bash
# Builds the HospitalManagWithBlockeGcp image and pushes it to Google Artifact Registry or Docker Hub.
# Run it from the repository root: ./scripts/build-push.sh
# Windows containers: run it on a Windows host (Git Bash or WSL cannot build them) in Windows-container mode.
set -e
set -o pipefail

PROJECT_NAME="HospitalManagWithBlockeGcp"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

command -v docker >/dev/null 2>&1 || { echo "ERROR: docker is not installed"; exit 1; }

echo "=== Build and push: $IMAGE_NAME ==="
echo "Choose the registry:"
echo "  1) Google Artifact Registry (GCP)"
echo "  2) Docker Hub"
read -r -p "Enter 1 or 2: " REGISTRY_CHOICE

if [ "$REGISTRY_CHOICE" = "1" ]; then
  command -v gcloud >/dev/null 2>&1 || { echo "ERROR: gcloud is not installed"; exit 1; }
  read -r -p "Enter the GCP project ID: " GCP_PROJECT
  read -r -p "Enter the Artifact Registry region (for example us-central1): " GCP_REGION
  read -r -p "Enter the Artifact Registry repository name: " GCP_REPOSITORY
  read -r -p "Enter IMAGE_TAG (press Enter for latest): " IMAGE_TAG
elif [ "$REGISTRY_CHOICE" = "2" ]; then
  read -r -p "Enter your Docker Hub username: " DOCKER_USERNAME
  read -r -s -p "Enter your Docker Hub password or access token: " DOCKER_PASSWORD
  echo
  read -r -p "Enter IMAGE_TAG (press Enter for latest): " IMAGE_TAG
else
  echo "ERROR: choose 1 or 2"
  exit 1
fi

IMAGE_TAG=$(echo "$IMAGE_TAG" | tr -cs 'A-Za-z0-9_.-' '-' | sed 's/^-*//;s/-*$//')
if [ -z "$IMAGE_TAG" ]; then
  IMAGE_TAG="latest"
fi

if [ "$REGISTRY_CHOICE" = "1" ]; then
  FULL_IMAGE_NAME="$GCP_REGION-docker.pkg.dev/$GCP_PROJECT/$GCP_REPOSITORY/$IMAGE_NAME:$IMAGE_TAG"
else
  DOCKER_USERNAME_LC=$(echo "$DOCKER_USERNAME" | tr '[:upper:]' '[:lower:]')
  FULL_IMAGE_NAME="$DOCKER_USERNAME_LC/$IMAGE_NAME:$IMAGE_TAG"
fi

echo "Building $FULL_IMAGE_NAME ..."
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .
echo "Build finished."

if [ "$REGISTRY_CHOICE" = "1" ]; then
  echo "Logging in to Artifact Registry ..."
  gcloud auth login
  gcloud config set project "$GCP_PROJECT"
  gcloud auth configure-docker "$GCP_REGION-docker.pkg.dev"
else
  echo "Logging in to Docker Hub ..."
  echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
fi

echo "Pushing $FULL_IMAGE_NAME ..."
docker push "$FULL_IMAGE_NAME"

echo "Done. Image pushed: $FULL_IMAGE_NAME"
echo "Use this image URI with scripts/deploy-image.sh"
