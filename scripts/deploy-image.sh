#!/bin/bash
# Deploys the HospitalManagWithBlocker image to Azure AKS (Windows node pool) with kubectl.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="hospitalmanagwithblocker"
NAMESPACE="hospitalmanagwithblocker"

echo "=== Deployment of $APP_NAME to Azure AKS ==="

command -v az >/dev/null 2>&1 || { echo "The Azure CLI (az) is required"; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "kubectl is required"; exit 1; }

read -r -p "Enter the Azure resource group: " RESOURCE_GROUP
read -r -p "Enter the AKS cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry/repository:tag, e.g. myacr.azurecr.io/$APP_NAME:latest): " IMAGE_URI

if [ -z "$RESOURCE_GROUP" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "Resource group, cluster name and image URI are required"
  exit 1
fi

# Credentials: stored in the Kubernetes Secret ${APP_NAME}-secrets, never in a manifest
read -r -s -p "Enter value for REDIS_CONNECTION_STRING (Azure Cache for Redis, e.g. name.redis.cache.windows.net:6380,password=...,ssl=True,abortConnect=False): " REDIS_CONNECTION_STRING
echo ""
read -r -s -p "Enter value for ConnectionStrings__sqlCon1 (SQL Server connection string): " SQL_CONNECTION_STRING
echo ""
if [ -z "$REDIS_CONNECTION_STRING" ] || [ -z "$SQL_CONNECTION_STRING" ]; then
  echo "Both connection strings are required: the application fails at start-up without them"
  exit 1
fi

echo "Configuring kubectl for the AKS cluster..."
if ! az aks get-credentials --resource-group "$RESOURCE_GROUP" --name "$CLUSTER_NAME" --overwrite-existing; then
  echo "az aks get-credentials failed. Check az login, the resource group and the cluster name."
  exit 1
fi
kubectl cluster-info || exit 1

echo "Checking for a Windows node pool..."
if ! kubectl get nodes -l kubernetes.io/os=windows --no-headers 2>/dev/null | grep -q .; then
  echo "WARNING: no Windows node found. Add a pool: az aks nodepool add --resource-group $RESOURCE_GROUP --cluster-name $CLUSTER_NAME --name npwin --os-type Windows --node-count 2"
fi

echo "Preparing the manifests..."
cp kubernetes/deployment.yaml kubernetes/deployment.yaml.orig
restore_manifest() {
  mv -f kubernetes/deployment.yaml.orig kubernetes/deployment.yaml
}
trap restore_manifest EXIT

sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the namespace..."
kubectl apply -f kubernetes/namespace.yaml || { echo "Applying namespace.yaml failed"; exit 1; }

echo "Creating the Secret ${APP_NAME}-secrets..."
kubectl create secret generic "${APP_NAME}-secrets" -n "$NAMESPACE" \
  --from-literal=REDIS_CONNECTION_STRING="$REDIS_CONNECTION_STRING" \
  --from-literal=ConnectionStrings__sqlCon1="$SQL_CONNECTION_STRING" \
  --dry-run=client -o yaml | kubectl apply -f - || { echo "Creating the Secret failed"; exit 1; }

echo "Applying the deployment, service and ingress..."
kubectl apply -f kubernetes/deployment.yaml || { echo "Applying deployment.yaml failed"; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "Applying service.yaml failed"; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "Applying ingress.yaml failed"; exit 1; }

echo "Waiting for the rollout (Windows images can take several minutes to pull)..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=900s; then
  echo "Rollout failed. Diagnose with: kubectl describe pods -n $NAMESPACE and kubectl logs deployment/$APP_NAME -n $NAMESPACE"
  echo "Roll back with: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  exit 1
fi

kubectl get pods,svc,ingress -n "$NAMESPACE"

INGRESS_ADDRESS=$(kubectl get ingress ${APP_NAME}-ingress -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
if [ -n "$INGRESS_ADDRESS" ]; then
  echo "Application URL: http://$INGRESS_ADDRESS/ (host ${APP_NAME}.example.com, health check at /health)"
else
  echo "The ingress has no address yet. Check again with: kubectl get ingress -n $NAMESPACE"
  echo "Application host: http://${APP_NAME}.example.com/"
fi

echo "To roll back a bad release: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
echo "Deployment finished."
