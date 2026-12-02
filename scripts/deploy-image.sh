#!/bin/bash
# Deploys the pushed HospitalManagWithBlockeGcp image to a GKE cluster with kubectl.
# Run it from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="hospitalmanagwithblockegcp"
NAMESPACE="hospitalmanagwithblockegcp"
SECRET_NAME="${APP_NAME}-secrets"

command -v gcloud >/dev/null 2>&1 || { echo "ERROR: gcloud is not installed"; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "ERROR: kubectl is not installed"; exit 1; }

echo "=== Deploy $APP_NAME to GCP GKE ==="
read -r -p "Enter the GCP project ID: " GCP_PROJECT
read -r -p "Enter the GKE zone (for example us-central1-a): " GCP_ZONE
read -r -p "Enter the GKE cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry path with tag, for example us-central1-docker.pkg.dev/<project>/<repo>/$APP_NAME:latest): " IMAGE_URI

if [ -z "$GCP_PROJECT" ] || [ -z "$GCP_ZONE" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "ERROR: project, zone, cluster name and image URI are all required"
  exit 1
fi

# Environment variables of the application: both hold credentials, so they go into the Kubernetes Secret
read -r -s -p "Enter value for ConnectionStrings__sqlCon1, the SQL Server connection string (hidden): " SQL_CONNECTION_STRING
echo
read -r -s -p "Enter value for REDIS_CONNECTION_STRING, the Redis session store (hidden): " REDIS_CONNECTION_STRING
echo
if [ -z "$SQL_CONNECTION_STRING" ] || [ -z "$REDIS_CONNECTION_STRING" ]; then
  echo "ERROR: both connection strings are required, the application cannot start without them"
  exit 1
fi

# deployment.yaml is restored after the deploy, so the placeholders are there for the next run
BACKUP_DIR=$(mktemp -d)
cp kubernetes/deployment.yaml "$BACKUP_DIR/deployment.yaml"
restore_manifest() {
  cp "$BACKUP_DIR/deployment.yaml" kubernetes/deployment.yaml
  rm -f kubernetes/deployment.yaml.bak
  rm -rf "$BACKUP_DIR"
}
trap restore_manifest EXIT

rollback_help() {
  echo "The deployment failed. To go back to the previous version run:"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "To look at the cause run:"
  echo "  kubectl describe pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
}

echo "Configuring kubectl for the cluster $CLUSTER_NAME ..."
if ! gcloud container clusters get-credentials "$CLUSTER_NAME" --zone "$GCP_ZONE" --project "$GCP_PROJECT"; then
  echo "ERROR: gcloud could not get the credentials of the cluster (check the cluster name, zone, project and your login: gcloud auth login)"
  exit 1
fi
kubectl cluster-info || exit 1

if ! kubectl get nodes -l kubernetes.io/os=windows --no-headers 2>/dev/null | grep -q .; then
  echo "WARNING: the cluster shows no Windows node. The pods stay Pending until a Windows node pool exists (GKE Standard cluster, WINDOWS_LTSC_CONTAINERD)."
fi

echo "Applying the namespace ..."
kubectl apply -f kubernetes/namespace.yaml || { rollback_help; exit 1; }

echo "Creating the Secret $SECRET_NAME ..."
kubectl create secret generic "$SECRET_NAME" -n "$NAMESPACE" \
  --from-literal=ConnectionStrings__sqlCon1="$SQL_CONNECTION_STRING" \
  --from-literal=REDIS_CONNECTION_STRING="$REDIS_CONNECTION_STRING" \
  --dry-run=client -o yaml | kubectl apply -f - || { rollback_help; exit 1; }

echo "Filling in the placeholders of kubernetes/deployment.yaml ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the Kubernetes manifests ..."
kubectl apply -f kubernetes/deployment.yaml || { rollback_help; exit 1; }
kubectl apply -f kubernetes/service.yaml || { rollback_help; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { rollback_help; exit 1; }

echo "Waiting for the rollout (Windows images are large, the first pull can take several minutes) ..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=900s; then
  rollback_help
  exit 1
fi

echo "=== Deployed resources ==="
kubectl get pods,svc,ingress -n "$NAMESPACE"

INGRESS_IP=$(kubectl get ingress "${APP_NAME}-ingress" -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
if [ -n "$INGRESS_IP" ]; then
  echo "Application URL: http://$INGRESS_IP/ (host rule: http://$APP_NAME.example.com/)"
else
  echo "The ingress has no address yet, the GKE load balancer takes a few minutes. Check with:"
  echo "  kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE"
  echo "Application URL once ready: http://$APP_NAME.example.com/ (point its DNS to the ingress address)"
fi

echo "To roll back: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
