#!/usr/bin/env bash
# ============================================================
# ImageFlow — Full Azure Deploy Script
# Run from the repo root (the folder containing api/ and worker/)
# Usage: bash deploy.sh
# ============================================================
set -euo pipefail

# ── CONFIG — edit these ──────────────────────────────────────
RESOURCE_GROUP="rg-image-pipeline"
LOCATION="northeurope"
STORAGE_ACCOUNT="stgimgpipeline"       # must be globally unique, lowercase, 3-24 chars
FUN_STORAGE="stgfunruntime"            # separate storage for Function runtime
SERVICE_BUS_NS="sb-image-pipeline"
FUNCTION_APP="fun-image-trigger"
ACR_NAME="acrimgpipeline"              # must be globally unique, alphanumeric
CONTAINER_ENV="cae-image-pipeline"
CONTAINER_APP="ca-image-worker"
QUEUE_NAME="image-processing-queue"
# ─────────────────────────────────────────────────────────────

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ImageFlow · Azure End-to-End Deploy        ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

# ── 0. Pre-flight ────────────────────────────────────────────
command -v az     >/dev/null || { echo "❌  Azure CLI not found. Install from https://aka.ms/installazurecli"; exit 1; }
command -v docker >/dev/null || { echo "❌  Docker not found."; exit 1; }
az account show   >/dev/null 2>&1 || { echo "❌  Not logged in. Run: az login"; exit 1; }
echo "✅  Pre-flight checks passed"

# ── 1. Resource Group ────────────────────────────────────────
echo ""
echo "▶  Creating resource group: $RESOURCE_GROUP"
az group create \
  --name     "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --output none

# ── 2. Storage Accounts ─────────────────────────────────────
echo "▶  Creating storage accounts"

az storage account create \
  --name               "$STORAGE_ACCOUNT" \
  --resource-group     "$RESOURCE_GROUP" \
  --location           "$LOCATION" \
  --sku                Standard_LRS \
  --kind               StorageV2 \
  --output none

az storage account create \
  --name               "$FUN_STORAGE" \
  --resource-group     "$RESOURCE_GROUP" \
  --location           "$LOCATION" \
  --sku                Standard_LRS \
  --output none

# Blob containers
STORAGE_KEY=$(az storage account keys list \
  --resource-group "$RESOURCE_GROUP" \
  --account-name   "$STORAGE_ACCOUNT" \
  --query          '[0].value' --output tsv)

az storage container create --name images-input  --account-name "$STORAGE_ACCOUNT" --account-key "$STORAGE_KEY" --output none
az storage container create --name images-output --account-name "$STORAGE_ACCOUNT" --account-key "$STORAGE_KEY" --output none
echo "   ✓ Containers: images-input, images-output"

# ── 3. Service Bus ───────────────────────────────────────────
echo "▶  Creating Service Bus namespace & queue"
az servicebus namespace create \
  --name           "$SERVICE_BUS_NS" \
  --resource-group "$RESOURCE_GROUP" \
  --location       "$LOCATION" \
  --sku            Standard \
  --output none

az servicebus queue create \
  --name             "$QUEUE_NAME" \
  --namespace-name   "$SERVICE_BUS_NS" \
  --resource-group   "$RESOURCE_GROUP" \
  --max-delivery-count 5 \
  --lock-duration    PT1M \
  --output none

# ── 4. Fetch connection strings ──────────────────────────────
echo "▶  Retrieving connection strings"

SB_CONN=$(az servicebus namespace authorization-rule keys list \
  --resource-group "$RESOURCE_GROUP" \
  --namespace-name "$SERVICE_BUS_NS" \
  --name           RootManageSharedAccessKey \
  --query          primaryConnectionString --output tsv)

STORAGE_CONN=$(az storage account show-connection-string \
  --resource-group "$RESOURCE_GROUP" \
  --name           "$STORAGE_ACCOUNT" \
  --output tsv)

FUN_STORAGE_CONN=$(az storage account show-connection-string \
  --resource-group "$RESOURCE_GROUP" \
  --name           "$FUN_STORAGE" \
  --output tsv)

# ── 5. Azure Container Registry ─────────────────────────────
echo "▶  Creating ACR and building worker image"
az acr create \
  --resource-group "$RESOURCE_GROUP" \
  --name           "$ACR_NAME" \
  --sku            Basic \
  --admin-enabled  true \
  --output none

az acr build \
  --registry "$ACR_NAME" \
  --image    image-worker:latest \
  ./worker

ACR_PASSWORD=$(az acr credential show \
  --name  "$ACR_NAME" \
  --query 'passwords[0].value' --output tsv)

# ── 6. Azure Function App ────────────────────────────────────
echo "▶  Creating Function App: $FUNCTION_APP"
az functionapp create \
  --resource-group              "$RESOURCE_GROUP" \
  --consumption-plan-location   "$LOCATION" \
  --runtime                     python \
  --runtime-version             3.11 \
  --functions-version           4 \
  --name                        "$FUNCTION_APP" \
  --storage-account             "$FUN_STORAGE" \
  --os-type                     Linux \
  --output none

echo "▶  Configuring Function App settings"
az functionapp config appsettings set \
  --name           "$FUNCTION_APP" \
  --resource-group "$RESOURCE_GROUP" \
  --settings \
    "AzureWebJobsStorage=$STORAGE_CONN" \
    "SERVICE_BUS_CONN_STR=$SB_CONN" \
    "STORAGE_CONN_STR=$STORAGE_CONN" \
    "STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT" \
    "STORAGE_ACCOUNT_KEY=$STORAGE_KEY" \
  --output none

# CORS — allow all origins (restrict in production)
az functionapp cors add \
  --resource-group "$RESOURCE_GROUP" \
  --name           "$FUNCTION_APP" \
  --allowed-origins "*" \
  --output none

echo "▶  Deploying Function App code"
(cd api && func azure functionapp publish "$FUNCTION_APP" --python)

FUNCTION_URL="https://${FUNCTION_APP}.azurewebsites.net/api"
echo "   ✓ Function App URL: $FUNCTION_URL"

# ── 7. Container Apps environment ───────────────────────────
echo "▶  Creating Container Apps environment"
az containerapp env create \
  --name           "$CONTAINER_ENV" \
  --resource-group "$RESOURCE_GROUP" \
  --location       "$LOCATION" \
  --output none

echo "▶  Deploying Container App worker"
az containerapp create \
  --name              "$CONTAINER_APP" \
  --resource-group    "$RESOURCE_GROUP" \
  --environment       "$CONTAINER_ENV" \
  --image             "${ACR_NAME}.azurecr.io/image-worker:latest" \
  --registry-server   "${ACR_NAME}.azurecr.io" \
  --registry-username "$ACR_NAME" \
  --registry-password "$ACR_PASSWORD" \
  --min-replicas 0 \
  --max-replicas 10 \
  --secrets \
    "sb-conn=$SB_CONN" \
    "storage-conn=$STORAGE_CONN" \
  --env-vars \
    "SERVICE_BUS_CONN_STR=secretref:sb-conn" \
    "STORAGE_CONN_STR=secretref:storage-conn" \
  --output none

# ── 8. KEDA autoscaler ───────────────────────────────────────
echo "▶  Configuring KEDA autoscaler (Service Bus queue depth)"
az containerapp update \
  --name                  "$CONTAINER_APP" \
  --resource-group        "$RESOURCE_GROUP" \
  --scale-rule-name       servicebus-scaler \
  --scale-rule-type       azure-servicebus \
  --scale-rule-auth       "connection=sb-conn" \
  --scale-rule-metadata \
    "queueName=$QUEUE_NAME" \
    "namespace=$SERVICE_BUS_NS" \
    "messageCount=5" \
    "activationMessageCount=1" \
  --output none

# ── 9. Done ──────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  ✅  Deploy complete!                                        ║"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "║                                                              ║"
echo "║  API Base URL (paste into frontend/index.html):             ║"
echo "║  $FUNCTION_URL"
echo "║                                                              ║"
echo "║  Next step — update your frontend:                          ║"
echo "║  Change API_BASE in frontend/index.html to the URL above    ║"
echo "║                                                              ║"
echo "║  Quick test:                                                 ║"
echo "║  az storage blob upload \\                                   ║"
echo "║    --account-name $STORAGE_ACCOUNT \\                       ║"
echo "║    --container-name images-input \\                         ║"
echo "║    --name test.jpg --file ./test.jpg --auth-mode login      ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# Write the API URL to a file so you can reference it later
echo "$FUNCTION_URL" > .function-url
