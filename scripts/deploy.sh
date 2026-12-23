#!/usr/bin/env bash
# 在 master151-v3-a 集群部署 tomcat-1。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

kubectl apply -f "$ROOT_DIR/manifests/00-namespace.yaml"
kubectl apply -f "$ROOT_DIR/manifests/01-configmap.yaml"
kubectl apply -f "$ROOT_DIR/manifests/02-deployment.yaml"
kubectl apply -f "$ROOT_DIR/manifests/03-service.yaml"
kubectl -n tomcat-1 rollout status deployment/tomcat-1 --timeout=300s

kubectl -n tomcat-1 get pods -o wide
kubectl -n tomcat-1 get service tomcat-1
curl -fsSI --max-time 10 http://10.20.50.151:30088/ | head -5
