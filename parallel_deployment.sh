#!/usr/bin/env fish
# ============================================================
# ImageFlow — Parallel Azure Deploy Script (Fish Shell)
# Run from the repo root (the folder containing api/ and worker/)
# Usage: fish deploy.fish
#
# Dependency graph & parallelism strategy:
#
#  [GROUP A — fully independent, run in parallel]
#   A1: Storage Account (main)      ──► blob containers, storage key
#   A2: Storage Account (functions) ──► (needed by Function App)
#   A3: Service Bus NS + Queue      ──► SB connection string
#   A4: ACR create                  ──► worker image build
#   A5: Static Web App create       ──► SWA deploy token
#
#  [GROUP B — depends on A; run B1 & B2 in parallel]
#   B1: ACR build (worker image)    ──► needs A4
#   B2: Container Apps Env create   ──► independent
#
#  [GROUP C — depends on B; run C1 & C2 in parallel]
#   C1: Function App create+deploy  ──► needs A1, A2, A3
#   C2: Container App deploy        ──► needs B1, B2, A3
#
#  [GROUP D — sequential finalization]
#   D1: KEDA scaler config          ──► needs C2
#   D2: SWA code deploy             ──► needs A5
#   D3: Lock CORS                   ──► needs C1, D2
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
set SWA_NAME         "swa-imageflow"
# ─────────────────────────────────────────────────────────────


# ── Helpers ───────────────────────────────────────────────────
function log_step
    echo ""
    echo "▶  $argv"
end

function log_ok
    echo "   ✓ $argv"
end

function log_err
    echo ""
    echo "❌  $argv" >&2
end

function wait_jobs
    # Wait for all background jobs; exit non-zero if any failed
    set -l failed 0
    for job in (jobs -p)
        wait $job
        or set failed 1
    end
    return $failed
end

# Write a timestamped line to a per-service log file under /tmp/imageflow-logs/
function bg_log
    set -l svc $argv[1]
    set -l msg $argv[2]
    mkdir -p /tmp/imageflow-logs
    echo "["(date '+%H:%M:%S')"] $msg" >> /tmp/imageflow-logs/$svc.log
end
# ─────────────────────────────────────────────────────────────


echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ImageFlow · Azure Parallel Deploy          ║"
echo "║   Fish Shell Edition                         ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

set DEPLOY_START (date +%s)


# ── 0. Pre-flight ─────────────────────────────────────────────
log_step "Step 0 — Pre-flight checks"

set -l preflight_ok 1

for tool in az docker func swa
    if not command -q $tool
        switch $tool
            case az
                log_err "Azure CLI not found. Install: https://aka.ms/installazurecli"
            case docker
                log_err "Docker not found. Install: https://www.docker.com/products/docker-desktop"
            case func
                log_err "Azure Functions Core Tools not found. Install: npm install -g azure-functions-core-tools@4"
            case swa
                log_err "Azure Static Web Apps CLI not found. Install: npm install -g @azure/static-web-apps-cli"
        end
        set preflight_ok 0
    end
end

if not az account show >/dev/null 2>&1
    log_err "Not logged in to Azure. Run: az login"
    set preflight_ok 0
end

if test ! -d api
    log_err "api/ directory not found — run from the repo root"
    set preflight_ok 0
end

if test ! -d worker
    log_err "worker/ directory not found — run from the repo root"
    set preflight_ok 0
end

if test ! -d frontend
    log_err "frontend/ directory not found — run from the repo root"
    set preflight_ok 0
end

if test $preflight_ok -eq 0
    exit 1
end

log_ok "All pre-flight checks passed"


# ── 1. Resource Group ──────────────────────────────────────────
log_step "Step 1 — Resource group: $RESOURCE_GROUP"

az group create \
  --name     $RESOURCE_GROUP \
  --location $LOCATION \
  --output none

log_ok "Resource group ready"


# ══════════════════════════════════════════════════════════════
# GROUP A — All independent; launch all in parallel
# ══════════════════════════════════════════════════════════════
log_step "Group A — Parallel: Storage (main + func) · Service Bus · ACR · SWA"
echo "   Launching 5 background tasks..."

# A1 — Main storage account
fish -c "
    az storage account create \
      --name           $STORAGE_ACCOUNT \
      --resource-group $RESOURCE_GROUP \
      --location       $LOCATION \
      --sku            Standard_LRS \
      --kind           StorageV2 \
      --output none \
    && echo DONE_STORAGE_MAIN \
    || echo FAIL_STORAGE_MAIN
" > /tmp/imageflow-a1.out 2>&1 &

# A2 — Function runtime storage account
fish -c "
    az storage account create \
      --name           $FUN_STORAGE \
      --resource-group $RESOURCE_GROUP \
      --location       $LOCATION \
      --sku            Standard_LRS \
      --kind           StorageV2 \
      --output none \
    && echo DONE_STORAGE_FUN \
    || echo FAIL_STORAGE_FUN
" > /tmp/imageflow-a2.out 2>&1 &

# A3 — Service Bus namespace + queue (sequential inside, but parallel with others)
fish -c "
    az servicebus namespace create \
      --name           $SERVICE_BUS_NS \
      --resource-group $RESOURCE_GROUP \
      --location       $LOCATION \
      --sku            Standard \
      --output none \
    && az servicebus queue create \
      --name               $QUEUE_NAME \
      --namespace-name     $SERVICE_BUS_NS \
      --resource-group     $RESOURCE_GROUP \
      --max-delivery-count 5 \
      --lock-duration      PT1M \
      --output none \
    && echo DONE_SERVICEBUS \
    || echo FAIL_SERVICEBUS
" > /tmp/imageflow-a3.out 2>&1 &

# A4 — ACR (just create; build happens in Group B after this)
fish -c "
    az acr create \
      --resource-group $RESOURCE_GROUP \
      --name           $ACR_NAME \
      --sku            Basic \
      --admin-enabled  true \
      --output none \
    && echo DONE_ACR \
    || echo FAIL_ACR
" > /tmp/imageflow-a4.out 2>&1 &

# A5 — Static Web App (create only; deploy in Group D)
fish -c "
    az staticwebapp create \
      --name           $SWA_NAME \
      --resource-group $RESOURCE_GROUP \
      --location       westeurope \
      --output none \
    && echo DONE_SWA \
    || echo FAIL_SWA
" > /tmp/imageflow-a5.out 2>&1 &

# Wait for all Group A jobs
wait

# ── Validate Group A outputs ───────────────────────────────────
set -l group_a_ok 1

for pair in \
    "a1:DONE_STORAGE_MAIN:Main storage account" \
    "a2:DONE_STORAGE_FUN:Function runtime storage" \
    "a3:DONE_SERVICEBUS:Service Bus namespace+queue" \
    "a4:DONE_ACR:Azure Container Registry" \
    "a5:DONE_SWA:Static Web App"

    set -l idx  (string split ':' $pair)[1]
    set -l done (string split ':' $pair)[2]
    set -l name (string split ':' $pair)[3]

    if grep -q $done /tmp/imageflow-$idx.out
        log_ok "$name"
    else
        log_err "$name FAILED — see /tmp/imageflow-$idx.out"
        set group_a_ok 0
    end
end

if test $group_a_ok -eq 0
    log_err "Group A had failures; aborting."
    exit 1
end


# ── Fetch all connection strings now that A1–A3 are done ──────
log_step "Fetching connection strings"

set STORAGE_KEY (az storage account keys list \
  --resource-group $RESOURCE_GROUP \
  --account-name   $STORAGE_ACCOUNT \
  --query          '[0].value' --output tsv)

set STORAGE_CONN (az storage account show-connection-string \
  --resource-group $RESOURCE_GROUP \
  --name           $STORAGE_ACCOUNT \
  --output tsv)

set FUN_STORAGE_CONN (az storage account show-connection-string \
  --resource-group $RESOURCE_GROUP \
  --name           $FUN_STORAGE \
  --output tsv)

set SB_CONN (az servicebus namespace authorization-rule keys list \
  --resource-group $RESOURCE_GROUP \
  --namespace-name $SERVICE_BUS_NS \
  --name           RootManageSharedAccessKey \
  --query          primaryConnectionString --output tsv)

set SWA_TOKEN (az staticwebapp secrets list \
  --name           $SWA_NAME \
  --resource-group $RESOURCE_GROUP \
  --query          "properties.apiKey" \
  --output tsv)

log_ok "All connection strings retrieved"


# ══════════════════════════════════════════════════════════════
# GROUP B — Parallel: ACR image build + Container Apps Env
# Both can run simultaneously; both needed before Group C
# ══════════════════════════════════════════════════════════════
log_step "Group B — Parallel: ACR worker build · Container Apps env"
echo "   ACR build streams to /tmp/imageflow-b1.out"

# B1 — Build and push worker image via ACR Tasks (cloud build, no local Docker needed)
fish -c "
    az acr build \
      --registry $ACR_NAME \
      --image    image-worker:latest \
      ./worker \
    && echo DONE_ACR_BUILD \
    || echo FAIL_ACR_BUILD
" > /tmp/imageflow-b1.out 2>&1 &

# B2 — Container Apps environment (independent of everything else at this point)
fish -c "
    az containerapp env create \
      --name           $CONTAINER_ENV \
      --resource-group $RESOURCE_GROUP \
      --location       $LOCATION \
      --output none \
    && echo DONE_CAE \
    || echo FAIL_CAE
" > /tmp/imageflow-b2.out 2>&1 &

# B3 — Blob containers (depends on A1 storage, fine now)
fish -c "
    az storage container create \
      --name         images-input \
      --account-name $STORAGE_ACCOUNT \
      --account-key  $STORAGE_KEY \
      --output none \
    && az storage container create \
      --name         images-output \
      --account-name $STORAGE_ACCOUNT \
      --account-key  $STORAGE_KEY \
      --output none \
    && echo DONE_BLOBS \
    || echo FAIL_BLOBS
" > /tmp/imageflow-b3.out 2>&1 &

echo "   Waiting for ACR build (this is the slow one)..."
wait

set -l group_b_ok 1

for pair in \
    "b1:DONE_ACR_BUILD:ACR worker image build" \
    "b2:DONE_CAE:Container Apps environment" \
    "b3:DONE_BLOBS:Blob containers (images-input / images-output)"

    set -l idx  (string split ':' $pair)[1]
    set -l done (string split ':' $pair)[2]
    set -l name (string split ':' $pair)[3]

    if grep -q $done /tmp/imageflow-$idx.out
        log_ok "$name"
    else
        log_err "$name FAILED — see /tmp/imageflow-$idx.out"
        set group_b_ok 0
    end
end

if test $group_b_ok -eq 0
    log_err "Group B had failures; aborting."
    exit 1
end

set ACR_PASSWORD (az acr credential show \
  --name  $ACR_NAME \
  --query 'passwords[0].value' --output tsv)

log_ok "Worker image pushed: $ACR_NAME.azurecr.io/image-worker:latest"


# ══════════════════════════════════════════════════════════════
# GROUP C — Parallel: Function App deploy + Container App deploy
# ══════════════════════════════════════════════════════════════
log_step "Group C — Parallel: Function App · Container App · SWA frontend"

# C1 — Function App: create, configure, deploy
fish -c "
    set -x RESOURCE_GROUP  '$RESOURCE_GROUP'
    set -x LOCATION        '$LOCATION'
    set -x FUNCTION_APP    '$FUNCTION_APP'
    set -x FUN_STORAGE     '$FUN_STORAGE'
    set -x STORAGE_CONN    '$STORAGE_CONN'
    set -x SB_CONN         '$SB_CONN'
    set -x STORAGE_ACCOUNT '$STORAGE_ACCOUNT'
    set -x STORAGE_KEY     '$STORAGE_KEY'

    az functionapp create \
      --resource-group            \$RESOURCE_GROUP \
      --consumption-plan-location \$LOCATION \
      --runtime                   python \
      --runtime-version           3.11 \
      --functions-version         4 \
      --name                      \$FUNCTION_APP \
      --storage-account           \$FUN_STORAGE \
      --os-type                   Linux \
      --output none \
    && az functionapp config appsettings set \
      --name           \$FUNCTION_APP \
      --resource-group \$RESOURCE_GROUP \
      --settings \
        'AzureWebJobsStorage='\$STORAGE_CONN \
        'SERVICE_BUS_CONN_STR='\$SB_CONN \
        'STORAGE_CONN_STR='\$STORAGE_CONN \
        'STORAGE_ACCOUNT_NAME='\$STORAGE_ACCOUNT \
        'STORAGE_ACCOUNT_KEY='\$STORAGE_KEY \
      --output none \
    && az functionapp cors add \
      --resource-group  \$RESOURCE_GROUP \
      --name            \$FUNCTION_APP \
      --allowed-origins '*' \
      --output none \
    && cd api \
    && func azure functionapp publish \$FUNCTION_APP --python --build remote --verbose \
    && echo DONE_FUNCAPP \
    || echo FAIL_FUNCAPP
" > /tmp/imageflow-c1.out 2>&1 &

# C2 — Container App: create with secrets + env vars
fish -c "
    az containerapp create \
      --name              '$CONTAINER_APP' \
      --resource-group    '$RESOURCE_GROUP' \
      --environment       '$CONTAINER_ENV' \
      --image             '$ACR_NAME.azurecr.io/image-worker:latest' \
      --registry-server   '$ACR_NAME.azurecr.io' \
      --registry-username '$ACR_NAME' \
      --registry-password '$ACR_PASSWORD' \
      --min-replicas 0 \
      --max-replicas 10 \
      --cpu   0.5 \
      --memory 1.0Gi \
      --secrets \
        'sb-conn=$SB_CONN' \
        'storage-conn=$STORAGE_CONN' \
      --env-vars \
        'SERVICE_BUS_CONN_STR=secretref:sb-conn' \
        'STORAGE_CONN_STR=secretref:storage-conn' \
      --output none \
    && echo DONE_CONTAINERAPP \
    || echo FAIL_CONTAINERAPP
" > /tmp/imageflow-c2.out 2>&1 &

# C3 — SWA frontend deploy (token already fetched in connection-string step)
fish -c "
    swa deploy \
      --app-location    ./frontend \
      --output-location '.' \
      --deployment-token '$SWA_TOKEN' \
      --env production \
    && echo DONE_SWADEPLOY \
    || echo FAIL_SWADEPLOY
" > /tmp/imageflow-c3.out 2>&1 &

echo "   Waiting (Function deploy is usually the longest)..."
wait

set -l group_c_ok 1

for pair in \
    "c1:DONE_FUNCAPP:Function App (create + deploy)" \
    "c2:DONE_CONTAINERAPP:Container App (create)" \
    "c3:DONE_SWADEPLOY:Static Web App (frontend deploy)"

    set -l idx  (string split ':' $pair)[1]
    set -l done (string split ':' $pair)[2]
    set -l name (string split ':' $pair)[3]

    if grep -q $done /tmp/imageflow-$idx.out
        log_ok "$name"
    else
        log_err "$name FAILED — see /tmp/imageflow-$idx.out"
        set group_c_ok 0
    end
end

if test $group_c_ok -eq 0
    log_err "Group C had failures; aborting."
    exit 1
end


# ── Validate Function count ────────────────────────────────────
set FUNC_COUNT (az functionapp function list \
  --name           $FUNCTION_APP \
  --resource-group $RESOURCE_GROUP \
  --query          'length(@)' --output tsv)

if test $FUNC_COUNT -lt 3
    log_err "Only $FUNC_COUNT function(s) registered — expected at least 3."
    echo "    Check api/requirements.txt contains all required packages:"
    echo "      azure-functions==1.21.3"
    echo "      azure-servicebus==7.12.0"
    echo "      azure-storage-blob==12.19.0"
    echo "      azure-data-tables==12.5.0"
    echo "    Re-run: cd api && func azure functionapp publish $FUNCTION_APP --python --build remote --verbose"
    exit 1
end

log_ok "$FUNC_COUNT functions registered"


# ── Collect final URLs ─────────────────────────────────────────
set FUNCTION_URL "https://$FUNCTION_APP.azurewebsites.net/api"

set SWA_HOSTNAME (az staticwebapp show \
  --name           $SWA_NAME \
  --resource-group $RESOURCE_GROUP \
  --query          defaultHostname \
  --output tsv)


# ══════════════════════════════════════════════════════════════
# GROUP D — Sequential finalization (order matters)
# ══════════════════════════════════════════════════════════════
log_step "Group D — KEDA autoscaler + CORS lockdown"

# D1 — KEDA scale rule on the Container App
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

log_ok "KEDA rule: wake on 1 message, +1 replica per 5 messages"

# D2 — Lock CORS to SWA hostname now that it's known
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

log_ok "CORS locked to https://$SWA_HOSTNAME"


# ── Persist URLs ───────────────────────────────────────────────
# echo $FUNCTION_URL  > .function-url
# echo $SWA_HOSTNAME  > .swa-hostname


# ── Elapsed time ───────────────────────────────────────────────
set DEPLOY_END (date +%s)
set ELAPSED (math $DEPLOY_END - $DEPLOY_START)
set ELAPSED_MIN (math --scale=1 $ELAPSED / 60)


# ── Done ───────────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════════════╗"
echo "║  ✅  Deploy complete in ~"$ELAPSED_MIN" min                              ║"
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
echo "║  Background task logs (for debugging):                           ║"
echo "║    ls /tmp/imageflow-*.out"
echo "║                                                                  ║"
echo "║  Tear down everything:                                           ║"
echo "║    az group delete --name $RESOURCE_GROUP --yes --no-wait"
echo "╚══════════════════════════════════════════════════════════════════╝"
echo ""
