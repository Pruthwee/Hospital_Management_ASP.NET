#!/bin/bash
# Deploys the pushed HospitalManagementWithBlocker image to AWS EKS (Windows node group) with kubectl.
# Run from the repository root:  ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="hospital-management-with-blocker"
NAMESPACE="$APP_NAME"
SECRET_NAME="$APP_NAME-secrets"

echo "=== Deploying $APP_NAME to AWS EKS ==="

for tool in aws kubectl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: $tool is not installed or not on the PATH."
    exit 1
  fi
done

read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the full image URI with registry and tag (for example 123456789012.dkr.ecr.us-east-1.amazonaws.com/$APP_NAME:latest): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "ERROR: the region, the cluster name and the image URI are required."
  exit 1
fi

# Environment variables of the application: none is a plain value except ASPNETCORE_ENVIRONMENT (fixed in deployment.yaml).
# Credentials are asked without echo and go to the Kubernetes Secret.
read -r -s -p "Enter value for ConnectionStrings__sqlCon1, the SQL Server connection string: " SQL_CONNECTION_STRING
echo ""
read -r -s -p "Enter value for REDIS_CONNECTION_STRING, the ElastiCache Redis connection string (host:6379,ssl=true,abortConnect=false): " REDIS_CONNECTION_STRING
echo ""
if [ -z "$SQL_CONNECTION_STRING" ] || [ -z "$REDIS_CONNECTION_STRING" ]; then
  echo "ERROR: ConnectionStrings__sqlCon1 and REDIS_CONNECTION_STRING are required, the application cannot start without them."
  exit 1
fi

echo "Configuring kubectl for the cluster $CLUSTER_NAME ..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" || { echo "ERROR: aws eks update-kubeconfig failed. Check the region, the cluster name and your AWS credentials."; exit 1; }
kubectl cluster-info || exit 1

# Keep the placeholders of the manifest for the next run: the original is restored when the script ends
cp kubernetes/deployment.yaml kubernetes/deployment.yaml.orig
trap 'mv -f kubernetes/deployment.yaml.orig kubernetes/deployment.yaml; rm -f kubernetes/*.bak' EXIT

echo "Filling in the placeholders ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the namespace ..."
kubectl apply -f kubernetes/namespace.yaml || { echo "ERROR: could not apply namespace.yaml"; exit 1; }

echo "Creating the Secret $SECRET_NAME ..."
kubectl create secret generic "$SECRET_NAME" -n "$NAMESPACE" \
  --from-literal=ConnectionStrings__sqlCon1="$SQL_CONNECTION_STRING" \
  --from-literal=REDIS_CONNECTION_STRING="$REDIS_CONNECTION_STRING" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Applying the deployment, the service and the ingress ..."
kubectl apply -f kubernetes/deployment.yaml || { echo "ERROR: could not apply deployment.yaml"; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "ERROR: could not apply service.yaml"; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "ERROR: could not apply ingress.yaml"; exit 1; }

echo "Waiting for the rollout (Windows images are large, the first pull can take several minutes) ..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=900s; then
  echo "ERROR: the rollout failed."
  echo "Inspect:   kubectl describe pods -n $NAMESPACE   and   kubectl logs deployment/$APP_NAME -n $NAMESPACE"
  echo "Roll back: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "Remove:    kubectl delete namespace $NAMESPACE"
  exit 1
fi

kubectl get pods,svc,ingress -n $NAMESPACE

INGRESS_HOST=$(kubectl get ingress $APP_NAME-ingress -n $NAMESPACE -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
  echo "Application URL: http://$INGRESS_HOST/SignUp.aspx (health: http://$INGRESS_HOST/health)"
else
  echo "The load balancer address is not ready yet. Run: kubectl get ingress -n $NAMESPACE"
fi

echo "To roll back to the previous version: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
