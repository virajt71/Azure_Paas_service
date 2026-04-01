#!/usr/bin/env fish
# ============================================================
# ImageFlow — Full Azure Deploy Script (Fish Shell)
# Run from the repo root (the folder containing api/, worker/, frontend/)
# Usage: fish deploy.sh
#
# Key fixes vs. original:
#   1. AzureWebJobsStorage → stgimgpipeline (image storage), not stgfunruntime.
#      The blob trigger watches images-input; it must point at the image account.
#   2. ALLOWED_ORIGIN app setting drives CORS in function_app.py instead of "*".
#      Set to "*" during deploy, locked to SWA hostname in the final step.
#   3. api-config.js is patched with the real Function URL before SWA deploy,
#      so the React app never needs a rebuild when the URL changes.
#   4. Frontend build step produces dist/ which is what SWA deploys.
# ============================================================

# ── CONFIG ───────────────────────────────────────────────────
set RESOURCE_GROUP   "rg-image-pipeline"
set LOCATION         "northeurope"
set STORAGE_ACCOUNT  "stgimgpipeline"   # image blobs + Table Storage
set FUN_STORAGE      "stgfunruntime"    # Function runtime internals only
set SERVICE_BUS_NS   "sb-image-pipeline"
set FUNCTION_APP     "fun-image-trigger"
set ACR_NAME         "acrimgpipeline"
set CONTAINER_ENV    "cae-image-pipeline"
set CONTAINER_APP    "ca-image-worker"
set QUEUE_NAME       "image-processing-queue"
set SWA_NAME         "swa-imageflow"
# ─────────────────────────────────────────────────────────────

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ImageFlow · Azure Deploy (Fixed)           ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

# ── 0. Pre-flight ─────────────────────────────────────────────
for tool in az func swa node
    if not command -q $tool
        echo "❌  $tool not found"
        exit 1
    end
end

if not az account show >/dev/null 2>&1
    echo "❌  Not logged in — run: az login"
    exit 1
end

for dir in api worker frontend
    if test ! -d $dir
        echo "❌  $dir/ not found — run from repo root"
        exit 1
    end
end

echo "✅  Pre-flight passed"

# ── 1. Resource group ─────────────────────────────────────────
echo ""
echo "▶ Step 1 — Resource group"
az group create --name $RESOURCE_GROUP --location $LOCATION --output none
echo "   ✓ $RESOURCE_GROUP ready"

# ── 2. Storage accounts ───────────────────────────────────────
echo ""
echo "▶ Step 2 — Storage accounts"

az storage account create \
  --name $STORAGE_ACCOUNT --resource-group $RESOURCE_GROUP \
  --location $LOCATION --sku Standard_LRS --kind StorageV2 --output none

az storage account create \
  --name $FUN_STORAGE --resource-group $RESOURCE_GROUP \
  --location $LOCATION --sku Standard_LRS --output none

# ── Fetch keys & connection strings ───────────────────────────
set STORAGE_KEY (az storage account keys list \
  --resource-group $RESOURCE_GROUP --account-name $STORAGE_ACCOUNT \
  --query '[0].value' --output tsv)

# FIX: STORAGE_CONN points at stgimgpipeline (image data + blob trigger source)
set STORAGE_CONN (az storage account show-connection-string \
  --resource-group $RESOURCE_GROUP --name $STORAGE_ACCOUNT --output tsv)

# FUN_STORAGE_CONN is only used as the Function App's internal runtime storage
set FUN_STORAGE_CONN (az storage account show-connection-string \
  --resource-group $RESOURCE_GROUP --name $FUN_STORAGE --output tsv)

# Blob containers
az storage container create \
  --name images-input  --account-name $STORAGE_ACCOUNT --account-key $STORAGE_KEY --output none
az storage container create \
  --name images-output --account-name $STORAGE_ACCOUNT --account-key $STORAGE_KEY --output none

echo "   ✓ Storage ready: $STORAGE_ACCOUNT (images), $FUN_STORAGE (runtime)"
echo "   ✓ Containers: images-input, images-output"

# ── 3. Service Bus ────────────────────────────────────────────
echo ""
echo "▶ Step 3 — Service Bus"

az servicebus namespace create \
  --name $SERVICE_BUS_NS --resource-group $RESOURCE_GROUP \
  --location $LOCATION --sku Standard --output none

az servicebus queue create \
  --name $QUEUE_NAME --namespace-name $SERVICE_BUS_NS \
  --resource-group $RESOURCE_GROUP \
  --max-delivery-count 5 --lock-duration PT1M --output none

set SB_CONN (az servicebus namespace authorization-rule keys list \
  --resource-group $RESOURCE_GROUP --namespace-name $SERVICE_BUS_NS \
  --name RootManageSharedAccessKey --query primaryConnectionString --output tsv)

echo "   ✓ Service Bus: $SERVICE_BUS_NS / $QUEUE_NAME"

# ── 4. Container Registry + worker image ──────────────────────
echo ""
echo "▶ Step 4 — ACR + worker image"

az acr create \
  --resource-group $RESOURCE_GROUP --name $ACR_NAME \
  --sku Basic --admin-enabled true --output none

az acr build --registry $ACR_NAME --image image-worker:latest ./worker

set ACR_PASSWORD (az acr credential show \
  --name $ACR_NAME --query 'passwords[0].value' --output tsv)

echo "   ✓ Image pushed: $ACR_NAME.azurecr.io/image-worker:latest"

# ── 5. Function App ───────────────────────────────────────────
echo ""
echo "▶ Step 5 — Function App"

az functionapp create \
  --resource-group $RESOURCE_GROUP \
  --consumption-plan-location $LOCATION \
  --runtime python --runtime-version 3.11 --functions-version 4 \
  --name $FUNCTION_APP \
  --storage-account $FUN_STORAGE \   # runtime internals only
  --os-type Linux --output none

# FIX: AzureWebJobsStorage → STORAGE_CONN (stgimgpipeline), not FUN_STORAGE_CONN.
# The blob trigger's `connection="AzureWebJobsStorage"` must resolve to the same
# account that holds images-input, or the trigger will never fire.
az functionapp config appsettings set \
  --name $FUNCTION_APP --resource-group $RESOURCE_GROUP \
  --settings \
    "AzureWebJobsStorage=$STORAGE_CONN" \
    "SERVICE_BUS_CONN_STR=$SB_CONN" \
    "STORAGE_CONN_STR=$STORAGE_CONN" \
    "STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT" \
    "STORAGE_ACCOUNT_KEY=$STORAGE_KEY" \
    "ALLOWED_ORIGIN=*" \
  --output none

# Temporary wildcard CORS — tightened in Step 9
az functionapp cors add \
  --resource-group $RESOURCE_GROUP --name $FUNCTION_APP \
  --allowed-origins "*" --output none

echo "   Deploying function code..."
cd api
func azure functionapp publish $FUNCTION_APP --python --build remote --verbose
cd ..

# Sanity check: all 3 functions must be registered
set FUNC_COUNT (az functionapp function list \
  --name $FUNCTION_APP --resource-group $RESOURCE_GROUP \
  --query 'length(@)' --output tsv)

if test $FUNC_COUNT -lt 3
    echo ""
    echo "❌  Only $FUNC_COUNT function(s) registered (expected 3)."
    echo "    Check api/requirements.txt has all 4 packages, then:"
    echo "    cd api && func azure functionapp publish $FUNCTION_APP --python --build remote --verbose"
    exit 1
end

set FUNCTION_URL "https://$FUNCTION_APP.azurewebsites.net/api"
echo "   ✓ $FUNC_COUNT functions registered"
echo "   ✓ API base: $FUNCTION_URL"

# ── 6. Container Apps + KEDA ──────────────────────────────────
echo ""
echo "▶ Step 6 — Container Apps + KEDA"

az containerapp env create \
  --name $CONTAINER_ENV --resource-group $RESOURCE_GROUP \
  --location $LOCATION --output none

az containerapp create \
  --name $CONTAINER_APP --resource-group $RESOURCE_GROUP \
  --environment $CONTAINER_ENV \
  --image "$ACR_NAME.azurecr.io/image-worker:latest" \
  --registry-server "$ACR_NAME.azurecr.io" \
  --registry-username $ACR_NAME \
  --registry-password $ACR_PASSWORD \
  --min-replicas 0 --max-replicas 10 \
  --cpu 0.5 --memory 1.0Gi \
  --secrets "sb-conn=$SB_CONN" "storage-conn=$STORAGE_CONN" \
  --env-vars \
    "SERVICE_BUS_CONN_STR=secretref:sb-conn" \
    "STORAGE_CONN_STR=secretref:storage-conn" \
  --output none

az containerapp update \
  --name $CONTAINER_APP --resource-group $RESOURCE_GROUP \
  --scale-rule-name servicebus-scaler \
  --scale-rule-type azure-servicebus \
  --scale-rule-auth "connection=sb-conn" \
  --scale-rule-metadata \
    "queueName=$QUEUE_NAME" \
    "namespace=$SERVICE_BUS_NS" \
    "messageCount=5" \
    "activationMessageCount=1" \
  --output none

echo "   ✓ Worker deployed (min=0, max=10, KEDA on queue depth)"

# ── 7. Static Web App ─────────────────────────────────────────
echo ""
echo "▶ Step 7 — Static Web App"

az staticwebapp create \
  --name $SWA_NAME --resource-group $RESOURCE_GROUP \
  --location "westeurope" --output none

set SWA_TOKEN (az staticwebapp secrets list \
  --name $SWA_NAME --resource-group $RESOURCE_GROUP \
  --query "properties.apiKey" --output tsv)

# FIX: Patch api-config.js with the real Function URL before deploying.
# The React app reads window.IMAGEFLOW_API_BASE at runtime from this file,
# so no rebuild is needed when the Function App name changes.
sed "s|__FUNCTION_APP_URL__|$FUNCTION_URL|g" frontend/api-config.js > /tmp/api-config-patched.js
cp /tmp/api-config-patched.js frontend/api-config.js

# Build the React app
cd frontend
if test -f package.json
    npm ci
    npm run build
    set DEPLOY_DIR "dist"
else
    set DEPLOY_DIR "."
end
cd ..

swa deploy ./frontend/$DEPLOY_DIR \
  --deployment-token $SWA_TOKEN \
  --env production

set SWA_HOSTNAME (az staticwebapp show \
  --name $SWA_NAME --resource-group $RESOURCE_GROUP \
  --query defaultHostname --output tsv)

echo "   ✓ Frontend: https://$SWA_HOSTNAME"

# ── 8. Lock CORS to SWA domain ────────────────────────────────
echo ""
echo "▶ Step 8 — Locking CORS to SWA domain"

# FIX: Update both the Azure CORS setting AND the ALLOWED_ORIGIN app setting
# so function_app.py returns the correct Access-Control-Allow-Origin header.
az functionapp cors remove \
  --resource-group $RESOURCE_GROUP --name $FUNCTION_APP \
  --allowed-origins "*" --output none

az functionapp cors add \
  --resource-group $RESOURCE_GROUP --name $FUNCTION_APP \
  --allowed-origins "https://$SWA_HOSTNAME" --output none

az functionapp config appsettings set \
  --name $FUNCTION_APP --resource-group $RESOURCE_GROUP \
  --settings "ALLOWED_ORIGIN=https://$SWA_HOSTNAME" --output none

echo "   ✓ CORS locked → https://$SWA_HOSTNAME"

# ── Done ──────────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════════════╗"
echo "║  ✅  Deploy complete!                                            ║"
echo "╠══════════════════════════════════════════════════════════════════╣"
echo "║  Frontend : https://$SWA_HOSTNAME"
echo "║  API      : $FUNCTION_URL"
echo "╠══════════════════════════════════════════════════════════════════╣"
echo "║  Smoke test:                                                     ║"
echo "║    curl -X POST $FUNCTION_URL/upload \\"
echo "║      -F 'images=@./test.jpg' -F 'operation=resize' \\"
echo "║      -F 'format=webp' -F 'width=800'"
echo "║                                                                  ║"
echo "║  Worker logs:                                                    ║"
echo "║    az containerapp logs show \\"
echo "║      --name $CONTAINER_APP \\"
echo "║      --resource-group $RESOURCE_GROUP --follow"
echo "║                                                                  ║"
echo "║  Tear down:                                                      ║"
echo "║    az group delete --name $RESOURCE_GROUP --yes --no-wait"
echo "╚══════════════════════════════════════════════════════════════════╝"
echo ""
