#!/usr/bin/env fish
# ============================================================
# ImageFlow — Full Azure Deploy Script (Fish Shell)
# Run from the repo root (the folder containing api/ and worker/)
# Usage: fish deploy.fish
# ============================================================

# ── CONFIG — edit these ──────────────────────────────────────
set RESOURCE_GROUP   "rg-image-pipeline"
set LOCATION         "northeurope"
set STORAGE_ACCOUNT  "stgimgpipeline"      # globally unique, lowercase, 3-24 chars
set FUN_STORAGE      "stgfunruntime"        # separate storage for Function runtime
set SERVICE_BUS_NS   "sb-image-pipeline"
set FUNCTION_APP     "fun-image-trigger"
set ACR_NAME         "acrimgpipeline"       # globally unique, alphanumeric
set CONTAINER_ENV    "cae-image-pipeline"
set CONTAINER_APP    "ca-image-worker"
set QUEUE_NAME       "image-processing-queue"
# ─────────────────────────────────────────────────────────────

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ImageFlow · Azure End-to-End Deploy        ║"
echo "║   Fish Shell Edition                         ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

# ── 0. Pre-flight ─────────────────────────────────────────────
if not command -q az
    echo "❌  Azure CLI not found. Install from https://aka.ms/installazurecli"
    exit 1
end

if not command -q docker
    echo "❌  Docker not found. Install from https://www.docker.com/products/docker-desktop"
    exit 1
end

if not command -q func
    echo "❌  Azure Functions Core Tools not found."
    echo "    Install: npm install -g azure-functions-core-tools@4"
    exit 1
end

if not command -q swa
    echo "❌  Azure Static Web Apps CLI not found."
    echo "    Install: npm install -g @azure/static-web-apps-cli"
    exit 1
end

if not az account show >/dev/null 2>&1
    echo "❌  Not logged in to Azure. Run: az login"
    exit 1
end

echo "✅  Pre-flight checks passed"

# ── 1. Resource Group ──────────────────────────────────────────
echo ""
echo "▶  Step 1 — Creating resource group: $RESOURCE_GROUP"

az group create \
  --name     $RESOURCE_GROUP \
  --location $LOCATION \
  --output none

echo "   ✓ Resource group ready"

# ── 2. Storage Accounts ────────────────────────────────────────
echo ""
echo "▶  Step 2 — Creating storage accounts"

az storage account create \
  --name           $STORAGE_ACCOUNT \
  --resource-group $RESOURCE_GROUP \
  --location       $LOCATION \
  --sku            Standard_LRS \
  --kind           StorageV2 \
  --output none

az storage account create \
  --name           $FUN_STORAGE \
  --resource-group $RESOURCE_GROUP \
  --location       $LOCATION \
  --sku            Standard_LRS \
  --output none

echo "   ✓ Storage accounts created"

# Fetch storage key
set STORAGE_KEY (az storage account keys list \
  --resource-group $RESOURCE_GROUP \
  --account-name   $STORAGE_ACCOUNT \
  --query          '[0].value' --output tsv)

# Blob containers
az storage container create \
  --name        images-input \
  --account-name $STORAGE_ACCOUNT \
  --account-key  $STORAGE_KEY \
  --output none

az storage container create \
  --name         images-output \
  --account-name $STORAGE_ACCOUNT \
  --account-key  $STORAGE_KEY \
  --output none

echo "   ✓ Blob containers created: images-input, images-output"

# ── 3. Service Bus ─────────────────────────────────────────────
echo ""
echo "▶  Step 3 — Creating Service Bus namespace & queue"

az servicebus namespace create \
  --name           $SERVICE_BUS_NS \
  --resource-group $RESOURCE_GROUP \
  --location       $LOCATION \
  --sku            Standard \
  --output none

az servicebus queue create \
  --name               $QUEUE_NAME \
  --namespace-name     $SERVICE_BUS_NS \
  --resource-group     $RESOURCE_GROUP \
  --max-delivery-count 5 \
  --lock-duration      PT1M \
  --output none

echo "   ✓ Service Bus namespace and queue ready"

# ── 4. Fetch connection strings ────────────────────────────────
echo ""
echo "▶  Step 4 — Retrieving connection strings"

set SB_CONN (az servicebus namespace authorization-rule keys list \
  --resource-group $RESOURCE_GROUP \
  --namespace-name $SERVICE_BUS_NS \
  --name           RootManageSharedAccessKey \
  --query          primaryConnectionString --output tsv)

set STORAGE_CONN (az storage account show-connection-string \
  --resource-group $RESOURCE_GROUP \
  --name           $STORAGE_ACCOUNT \
  --output tsv)

set FUN_STORAGE_CONN (az storage account show-connection-string \
  --resource-group $RESOURCE_GROUP \
  --name           $FUN_STORAGE \
  --output tsv)

echo "   ✓ Connection strings retrieved"

# ── 5. Azure Container Registry & Worker Image ─────────────────
echo ""
echo "▶  Step 5 — Creating ACR and building worker image"

az acr create \
  --resource-group $RESOURCE_GROUP \
  --name           $ACR_NAME \
  --sku            Basic \
  --admin-enabled  true \
  --output none

echo "   ✓ ACR created: $ACR_NAME"
echo "   Building worker image (runs in cloud, no local Docker needed)..."

az acr build \
  --registry $ACR_NAME \
  --image    image-worker:latest \
  ./worker

set ACR_PASSWORD (az acr credential show \
  --name  $ACR_NAME \
  --query 'passwords[0].value' --output tsv)

echo "   ✓ Worker image built and pushed: $ACR_NAME.azurecr.io/image-worker:latest"

# ── 6. Azure Function App ──────────────────────────────────────
echo ""
echo "▶  Step 6 — Creating Function App: $FUNCTION_APP"

az functionapp create \
  --resource-group            $RESOURCE_GROUP \
  --consumption-plan-location $LOCATION \
  --runtime                   python \
  --runtime-version           3.11 \
  --functions-version         4 \
  --name                      $FUNCTION_APP \
  --storage-account           $FUN_STORAGE \
  --os-type                   Linux \
  --output none

echo "   ✓ Function App created"

echo "   Configuring app settings..."

az functionapp config appsettings set \
  --name           $FUNCTION_APP \
  --resource-group $RESOURCE_GROUP \
  --settings \
    "AzureWebJobsStorage=$STORAGE_CONN" \
    "SERVICE_BUS_CONN_STR=$SB_CONN" \
    "STORAGE_CONN_STR=$STORAGE_CONN" \
    "STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT" \
    "STORAGE_ACCOUNT_KEY=$STORAGE_KEY" \
  --output none

# CORS — wildcard for now; locked to SWA domain after Step 9
az functionapp cors add \
  --resource-group  $RESOURCE_GROUP \
  --name            $FUNCTION_APP \
  --allowed-origins "*" \
  --output none

echo "   Deploying function code..."

# --build remote lets Azure's Oryx build system handle dependencies
# using the correct Python 3.11 runtime — local Python version doesn't matter
cd api
func azure functionapp publish $FUNCTION_APP --python --build remote --verbose
cd ..

# Verify all three functions were registered
set FUNC_COUNT (az functionapp function list \
  --name           $FUNCTION_APP \
  --resource-group $RESOURCE_GROUP \
  --query          'length(@)' --output tsv)

if test $FUNC_COUNT -lt 3
    echo ""
    echo "❌  Only $FUNC_COUNT function(s) registered — expected 3."
    echo "    Check api/requirements.txt contains all 4 packages:"
    echo "      azure-functions==1.21.3"
    echo "      azure-servicebus==7.12.0"
    echo "      azure-storage-blob==12.19.0"
    echo "      azure-data-tables==12.5.0"
    echo "    Then re-run: cd api && func azure functionapp publish $FUNCTION_APP --python --build remote --verbose"
    exit 1
end

set FUNCTION_URL "https://$FUNCTION_APP.azurewebsites.net/api"
echo "   ✓ $FUNC_COUNT functions registered"
echo "   ✓ Function App URL: $FUNCTION_URL"

# ── 7. Container Apps Environment ─────────────────────────────
echo ""
echo "▶  Step 7 — Creating Container Apps environment"

az containerapp env create \
  --name           $CONTAINER_ENV \
  --resource-group $RESOURCE_GROUP \
  --location       $LOCATION \
  --output none

echo "   ✓ Container Apps environment ready"

echo "   Deploying worker container..."

az containerapp create \
  --name              $CONTAINER_APP \
  --resource-group    $RESOURCE_GROUP \
  --environment       $CONTAINER_ENV \
  --image             "$ACR_NAME.azurecr.io/image-worker:latest" \
  --registry-server   "$ACR_NAME.azurecr.io" \
  --registry-username $ACR_NAME \
  --registry-password $ACR_PASSWORD \
  --min-replicas 0 \
  --max-replicas 10 \
  --secrets \
    "sb-conn=$SB_CONN" \
    "storage-conn=$STORAGE_CONN" \
  --env-vars \
    "SERVICE_BUS_CONN_STR=secretref:sb-conn" \
    "STORAGE_CONN_STR=secretref:storage-conn" \
  --output none

echo "   ✓ Worker container deployed (min-replicas=0, scales to zero when idle)"

# ── 8. KEDA Autoscaler ─────────────────────────────────────────
echo ""
echo "▶  Step 8 — Configuring KEDA autoscaler (Service Bus queue depth)"

az containerapp update \
  --name            $CONTAINER_APP \
  --resource-group  $RESOURCE_GROUP \
  --scale-rule-name servicebus-scaler \
  --scale-rule-type azure-servicebus \
  --scale-rule-auth "connection=sb-conn" \
  --scale-rule-metadata \
    "queueName=$QUEUE_NAME" \
    "namespace=$SERVICE_BUS_NS" \
    "messageCount=5" \
    "activationMessageCount=1" \
  --output none

echo "   ✓ KEDA rule set: wake on 1 message, +1 replica per 5 messages"

# ── 9. Frontend (Azure Static Web Apps) ────────────────────────
echo ""
echo "▶  Step 9 — Deploying frontend to Azure Static Web Apps"

az staticwebapp create \
  --name           swa-imageflow \
  --resource-group $RESOURCE_GROUP \
  --location       "westeurope" \
  --output none

set SWA_TOKEN (az staticwebapp secrets list \
  --name           swa-imageflow \
  --resource-group $RESOURCE_GROUP \
  --query          "properties.apiKey" \
  --output tsv)

# --app-location points at the static files folder.
# --output-location "." prevents SWA CLI from auto-detecting the sibling
# api/ directory and trying to deploy it as a Node.js API — the Python
# Function App is already deployed separately in Step 6.
swa deploy \
  --app-location    ./frontend \
  --output-location "." \
  --deployment-token $SWA_TOKEN \
  --env production

set SWA_HOSTNAME (az staticwebapp show \
  --name           swa-imageflow \
  --resource-group $RESOURCE_GROUP \
  --query          defaultHostname \
  --output tsv)

echo "   ✓ Frontend deployed: https://$SWA_HOSTNAME"

# ── 10. Lock CORS to SWA domain ────────────────────────────────
echo ""
echo "▶  Step 10 — Locking CORS to SWA domain"

az functionapp cors remove \
  --resource-group  $RESOURCE_GROUP \
  --name            $FUNCTION_APP \
  --allowed-origins "*" \
  --output none

az functionapp cors add \
  --resource-group  $RESOURCE_GROUP \
  --name            $FUNCTION_APP \
  --allowed-origins "https://$SWA_HOSTNAME" \
  --output none

echo "   ✓ CORS locked to https://$SWA_HOSTNAME"

# ── 11. Done ───────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════════════╗"
echo "║  ✅  Deploy complete!                                            ║"
echo "╠══════════════════════════════════════════════════════════════════╣"
echo "║                                                                  ║"
echo "║  Frontend:                                                       ║"
echo "║    https://$SWA_HOSTNAME"
echo "║                                                                  ║"
echo "║  API Base URL:                                                   ║"
echo "║    $FUNCTION_URL"
echo "║                                                                  ║"
echo "║  Quick smoke test:                                               ║"
echo "║    curl -X POST $FUNCTION_URL/upload \\"
echo "║      -F 'images=@./test.jpg' \\"
echo "║      -F 'operation=resize' \\"
echo "║      -F 'format=webp' \\"
echo "║      -F 'width=800'"
echo "║                                                                  ║"
echo "║  Check worker logs:                                              ║"
echo "║    az containerapp logs show \\"
echo "║      --name $CONTAINER_APP \\"
echo "║      --resource-group $RESOURCE_GROUP --follow"
echo "║                                                                  ║"
echo "║  Tear down everything:                                           ║"
echo "║    az group delete --name $RESOURCE_GROUP --yes --no-wait"
echo "╚══════════════════════════════════════════════════════════════════╝"
echo ""

# Persist URLs for later reference
# echo $FUNCTION_URL    > .function-url
# echo $SWA_HOSTNAME    > .swa-hostname

