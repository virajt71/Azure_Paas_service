# ImageFlow — Azure Deployment Guide

End-to-end walkthrough for deploying the ImageFlow image processing pipeline on Azure.
By the end you will have a live frontend URL and a fully working image processing pipeline.

---

## Table of Contents

1. [Prerequisites](#1-prerequisites)
2. [Project Structure](#2-project-structure)
3. [Resource Group & Storage](#3-resource-group--storage)
4. [Service Bus](#4-service-bus)
5. [Azure Function App](#5-azure-function-app)
6. [Container Registry & Worker Image](#6-container-registry--worker-image)
7. [Container Apps & KEDA Autoscaler](#7-container-apps--keda-autoscaler)
8. [Deploy the Frontend (Azure Static Web Apps)](#8-deploy-the-frontend-azure-static-web-apps)
9. [Wire the Frontend](#9-wire-the-frontend)
10. [Test the Pipeline](#10-test-the-pipeline)
11. [Monitor & Troubleshoot](#11-monitor--troubleshoot)
12. [One-Shot Deploy Script](#12-one-shot-deploy-script)
13. [Production Hardening](#13-production-hardening)
14. [Tear Down](#14-tear-down)

---

## 1. Prerequisites

| Tool | Version | Install |
|------|---------|---------|
| Azure CLI | ≥ 2.55 | https://aka.ms/installazurecli |
| Azure Functions Core Tools | v4 | `npm install -g azure-functions-core-tools@4` |
| Docker Desktop | any | https://www.docker.com/products/docker-desktop |
| Python | any (3.9+) | https://python.org |
| SWA CLI | latest | `npm install -g @azure/static-web-apps-cli` |

> ℹ️ **Local Python version does not need to match Azure.** The Function App runs Python 3.11 on Azure, but the `--build remote` flag (used in Step 5.5) tells the CLI to skip local build entirely and let Azure's Oryx build system handle everything with the correct runtime. The version mismatch warning printed by `func publish` is harmless and can be ignored.

**Log in:**

```bash
az login
az account set --subscription "<your-subscription-id>"
az account show
```

---

## 2. Project Structure

```
imageflow/
├── deploy.sh                 ← one-shot automated deploy
├── api/
│   ├── function_app.py       ← upload, status, blob_trigger
│   ├── host.json
│   ├── local.settings.json   ← local dev only, never deployed
│   └── requirements.txt      ← must contain all 4 Azure packages (built remotely by Oryx)
├── worker/
│   ├── worker.py             ← image processor
│   ├── Dockerfile            ← must use python:3.11-slim
│   └── requirements.txt      ← must contain Pillow, NOT azure-functions
└── frontend/
    └── index.html
```

> All commands run from the **repo root** (`imageflow/`) unless noted otherwise.

---

## 3. Resource Group & Storage

### 3.1 — Resource group

```bash
az group create \
  --name rg-image-pipeline \
  --location northeurope
```

> Run `az account list-locations --output table` to find a region near you.

### 3.2 — Storage accounts

```bash
# Image data — blobs + job state table
az storage account create \
  --name stgimgpipeline \
  --resource-group rg-image-pipeline \
  --location northeurope \
  --sku Standard_LRS \
  --kind StorageV2

# Function runtime (separate account is Azure best practice)
az storage account create \
  --name stgfunruntime \
  --resource-group rg-image-pipeline \
  --location northeurope \
  --sku Standard_LRS
```

> Names must be globally unique, 3–24 lowercase alphanumeric characters. Add a suffix if `stgimgpipeline` is taken (e.g. `stgimgpipeline42`).

### 3.3 — Blob containers

```bash
set STORAGE_KEY (az storage account keys list \
      --resource-group rg-image-pipeline \
      --account-name stgimgpipeline \
      --query '[0].value' --output tsv)

az storage container create --name images-input  --account-name stgimgpipeline --account-key "$STORAGE_KEY"
az storage container create --name images-output --account-name stgimgpipeline --account-key "$STORAGE_KEY"
```

---

## 4. Service Bus

### 4.1 — Namespace

```bash
az servicebus namespace create \
  --name sb-image-pipeline \
  --resource-group rg-image-pipeline \
  --location northeurope \
  --sku Standard
```

### 4.2 — Queue

```bash
az servicebus queue create \
  --name image-processing-queue \
  --namespace-name sb-image-pipeline \
  --resource-group rg-image-pipeline \
  --max-delivery-count 5 \
  --lock-duration PT1M
```

`--max-delivery-count 5` — dead-letter after 5 failed attempts.  
`--lock-duration PT1M` — worker has 60 s to process before the message reappears.

### 4.3 — Connection string

```bash
set SB_CONN (az servicebus namespace authorization-rule keys list \
      --resource-group rg-image-pipeline \
      --namespace-name sb-image-pipeline \
      --name RootManageSharedAccessKey \
      --query primaryConnectionString --output tsv)
```

---

## 5. Azure Function App

Three functions are deployed:

| Function | Trigger | Purpose |
|----------|---------|---------|
| `upload` | HTTP POST `/api/upload` | Receives image + options, writes to Blob, creates job record |
| `status` | HTTP GET `/api/status/{jobId}` | Reads Table Storage, returns SAS download URL when done |
| `blob_trigger` | Blob created in `images-input` | Reads job metadata, enqueues Service Bus message |

### 5.1 — Connection strings

```bash
set STORAGE_CONN (az storage account show-connection-string \
      --resource-group rg-image-pipeline \
      --name stgimgpipeline \
      --output tsv)
```

### 5.2 — Create the Function App

```bash
az functionapp create \
  --resource-group rg-image-pipeline \
  --consumption-plan-location northeurope \
  --runtime python \
  --runtime-version 3.11 \
  --functions-version 4 \
  --name fun-image-trigger \
  --storage-account stgfunruntime \
  --os-type Linux
```

The name `fun-image-trigger` becomes the URL base: `https://fun-image-trigger.azurewebsites.net/api`

### 5.3 — App settings

```bash
az functionapp config appsettings set \
  --name fun-image-trigger \
  --resource-group rg-image-pipeline \
  --settings \
    "AzureWebJobsStorage=$STORAGE_CONN" \
    "SERVICE_BUS_CONN_STR=$SB_CONN" \
    "STORAGE_CONN_STR=$STORAGE_CONN" \
    "STORAGE_ACCOUNT_NAME=stgimgpipeline" \
    "STORAGE_ACCOUNT_KEY=$STORAGE_KEY"
```

### 5.4 — CORS (temporary wildcard)

```bash
az functionapp cors add \
  --resource-group rg-image-pipeline \
  --name fun-image-trigger \
  --allowed-origins "*"
```

This is locked to the real SWA domain in Step 8.5.

### 5.5 — Deploy the code

**Verify `api/requirements.txt` has all four packages before publishing:**

```txt
azure-functions==1.21.3
azure-servicebus==7.12.0
azure-storage-blob==12.19.0
azure-data-tables==12.5.0
```

**Publish using remote build** — this skips local Python entirely and lets Azure's Oryx build system install all dependencies using Python 3.11 on the server. No local virtualenv needed, and your local Python version doesn't matter.

```bash
cd api
func azure functionapp publish fun-image-trigger --python --build remote --verbose
cd ..
```

> You will see a warning: `Local python version '3.x.x' is different from the version expected`. This is harmless — `--build remote` means the local Python version is never used.

**The final output must list all three functions:**

```
Functions in fun-image-trigger:
  upload       - [httpTrigger]
  status       - [httpTrigger]
  blob_trigger - [blobTrigger]
```

> If the list is blank, the remote build failed — check that `requirements.txt` has all four packages and rerun with `--verbose` to see the full Oryx output.

### 5.6 — Verify

```bash
az functionapp function list \
  --name fun-image-trigger \
  --resource-group rg-image-pipeline \
  --output table
```

All three functions should show `Enabled`.

---

## 6. Container Registry & Worker Image

### 6.1 — Verify worker files before building

Two files must be correct or the container crashes silently on startup.

**`worker/requirements.txt`** — must include `Pillow`, must NOT include `azure-functions`:

```txt
azure-servicebus==7.12.0
azure-storage-blob==12.19.0
azure-data-tables==12.5.0
Pillow==10.2.0
```

**`worker/Dockerfile`** — must use `python:3.11-slim` and suppress debconf warnings:

```dockerfile
FROM python:3.11-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    fonts-dejavu-core \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY worker.py .
CMD ["python", "-u", "worker.py"]
```

> `DEBIAN_FRONTEND=noninteractive` silences the harmless `debconf: unable to initialize frontend` warnings produced by `apt-get` in non-interactive builds.

### 6.2 — Create Container Registry

```bash
az acr create \
  --resource-group rg-image-pipeline \
  --name acrimgpipeline \
  --sku Basic \
  --admin-enabled true
```

### 6.3 — Build and push the image

```bash
az acr build \
  --registry acrimgpipeline \
  --image image-worker:latest \
  ./worker
```

No local Docker daemon needed — the build runs in the cloud.

**After the build, confirm Pillow was installed** by scanning the pip log section for:

```
Collecting Pillow
```

If `Pillow` is absent, fix `worker/requirements.txt` and rebuild. A container without Pillow crashes immediately with `ModuleNotFoundError: No module named 'PIL'` and silently stalls all queue messages.

Check the most recent build log at any time:

```bash
az acr task logs --registry acrimgpipeline
```

### 6.4 — Registry password

```bash
set ACR_PASSWORD (az acr credential show \
      --name acrimgpipeline \
      --query 'passwords[0].value' --output tsv)
```

---

## 7. Container Apps & KEDA Autoscaler

### 7.1 — Environment

```bash
az containerapp env create \
  --name cae-image-pipeline \
  --resource-group rg-image-pipeline \
  --location northeurope
```

### 7.2 — Deploy the worker

```bash
az containerapp create \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --environment cae-image-pipeline \
  --image acrimgpipeline.azurecr.io/image-worker:latest \
  --registry-server acrimgpipeline.azurecr.io \
  --registry-username acrimgpipeline \
  --registry-password "$ACR_PASSWORD" \
  --min-replicas 0 \
  --max-replicas 10 \
  --secrets \
    "sb-conn=$SB_CONN" \
    "storage-conn=$STORAGE_CONN" \
  --env-vars \
    "SERVICE_BUS_CONN_STR=secretref:sb-conn" \
    "STORAGE_CONN_STR=secretref:storage-conn"
```

`--min-replicas 0` — scales to zero when idle, no cost when the queue is empty.

### 7.3 — KEDA autoscaler

```bash
az containerapp update \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --scale-rule-name servicebus-scaler \
  --scale-rule-type azure-servicebus \
  --scale-rule-auth "connection=sb-conn" \
  --scale-rule-metadata \
    "queueName=image-processing-queue" \
    "namespace=sb-image-pipeline" \
    "messageCount=5" \
    "activationMessageCount=1"
```

| Metadata | Value | Effect |
|----------|-------|--------|
| `messageCount` | `5` | One new replica per 5 queued messages |
| `activationMessageCount` | `1` | Wake from zero on the first message |

### 7.4 — Redeploying the worker after a fix

Using the same `latest` tag may reuse the cached image. Always use `--revision-suffix` with an incrementing value to force a fresh pull:

```bash
# 1. Rebuild
az acr build \
  --registry acrimgpipeline \
  --image image-worker:latest \
  ./worker

# 2. Force new revision — increment each time: v2, v3, v4 ...
az containerapp update \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --image acrimgpipeline.azurecr.io/image-worker:latest \
  --revision-suffix v2

# 3. Confirm clean startup
az containerapp logs show \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --tail 20
```

A healthy worker prints:
```
Worker started — listening on Service Bus queue…
```

Stuck queue messages from previous failed runs are consumed automatically — no need to re-upload images.

---

## 8. Deploy the Frontend (Azure Static Web Apps)

### 8.1 — Create the app

```bash
az staticwebapp create \
  --name swa-imageflow \
  --resource-group rg-image-pipeline \
  --location "westeurope"
```

> Run `az staticwebapp list-locations --output table` to see supported regions.

### 8.2 — Get deployment token

```bash
set SWA_TOKEN (az staticwebapp secrets list \
      --name swa-imageflow \
      --resource-group rg-image-pipeline \
      --query "properties.apiKey" \
      --output tsv)
```

### 8.3 — Deploy

```bash
swa deploy ./frontend \
  --deployment-token "$SWA_TOKEN" \
  --env production
```

The URL is printed on success: `✔ Project deployed to https://<hostname>.azurestaticapps.net`

### 8.4 — Save your hostname

```bash
set SWA_HOSTNAME (az staticwebapp show \
      --name swa-imageflow \
      --resource-group rg-image-pipeline \
      --query defaultHostname \
      --output tsv)
```

### 8.5 — Lock CORS to your SWA domain

```bash
az functionapp cors remove \
  --resource-group rg-image-pipeline \
  --name fun-image-trigger \
  --allowed-origins "*"

az functionapp cors add \
  --resource-group rg-image-pipeline \
  --name fun-image-trigger \
  --allowed-origins "https://$SWA_HOSTNAME"
```

---

## 9. Wire the Frontend

Open `frontend/index.html` and confirm this line matches your Function App name:

```javascript
const API_BASE = window.IMAGEFLOW_API_BASE || 'https://fun-image-trigger.azurewebsites.net/api';
```

If you used a different Function App name, update it here, then redeploy:

```bash
swa deploy ./frontend \
  --deployment-token "$SWA_TOKEN" \
  --env production
```

> Re-fetch the token if your shell session has reset:
> ```bash
> set SWA_TOKEN (az staticwebapp secrets list \
>       --name swa-imageflow \
>       --resource-group rg-image-pipeline \
>       --query "properties.apiKey" --output tsv)
> ```

**Preview locally against the live Azure backend:**

```bash
swa start ./frontend --api-location https://fun-image-trigger.azurewebsites.net/api
# Open http://localhost:4280
```

---

## 10. Test the Pipeline

### 10.1 — Confirm functions are registered

```bash
az functionapp function list \
  --name fun-image-trigger \
  --resource-group rg-image-pipeline \
  --output table
```

All three functions must show `Enabled`. If the list is empty, return to Step 5.5 and republish with `--build remote`.

### 10.2 — End-to-end HTTP test

```bash
# Upload
curl -X POST https://fun-image-trigger.azurewebsites.net/api/upload \
  -F "images=@./test-photo.jpg" \
  -F "operation=resize" \
  -F "format=webp" \
  -F "width=800"
# → { "jobId": "abc-123-..." }

# Poll until done (replace <jobId>)
curl https://fun-image-trigger.azurewebsites.net/api/status/<jobId>
# → { "status": "done", "outputUrl": "https://stgimgpipeline.blob...", "outputSize": 54321 }
```

### 10.3 — Verify each stage

**Queue depth** (should reach 1 then drop to 0):

```bash
az servicebus queue show \
  --resource-group rg-image-pipeline \
  --namespace-name sb-image-pipeline \
  --name image-processing-queue \
  --query "{active:countDetails.activeMessageCount, deadLetter:countDetails.deadLetterMessageCount}"
```

**Output blob created:**

```bash
az storage blob list \
  --account-name stgimgpipeline \
  --container-name images-output \
  --output table
```

**Live worker logs:**

```bash
az containerapp logs show \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --follow
```

---

## 11. Monitor & Troubleshoot

### Enable Application Insights

```bash
az monitor app-insights component create \
  --app appi-image-pipeline \
  --location northeurope \
  --resource-group rg-image-pipeline \
  --application-type web

set APPINSIGHTS_KEY (az monitor app-insights component show \
      --app appi-image-pipeline \
      --resource-group rg-image-pipeline \
      --query instrumentationKey --output tsv)

az functionapp config appsettings set \
  --name fun-image-trigger \
  --resource-group rg-image-pipeline \
  --settings "APPINSIGHTS_INSTRUMENTATIONKEY=$APPINSIGHTS_KEY"
```

### Key metrics

| Metric | Location | Healthy |
|--------|----------|---------|
| Active message count | Service Bus → Queue → Overview | < 100 |
| Dead-letter count | Service Bus → Queue → Dead-letter | 0 |
| Function execution duration | App Insights → Performance | < 2 s |
| Container replica count | Container Apps → Scale | 0–10 |
| Blob upload latency | Storage → Metrics | < 500 ms |

### Diagnosing: images-input has blobs but images-output stays empty

```bash
# 1. Check the queue
az servicebus queue show \
  --resource-group rg-image-pipeline \
  --namespace-name sb-image-pipeline \
  --name image-processing-queue \
  --query "{active:countDetails.activeMessageCount, deadLetter:countDetails.deadLetterMessageCount}"
```

- `active > 0` → message arrived, worker not consuming (crashed or KEDA not waking it)
- `deadLetter > 0` → worker received the message but threw an exception
- both `0` → blob trigger never enqueued anything — redeploy Function App (Step 5.5)

```bash
# 2. Check worker logs for crash details
az containerapp logs show \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --tail 50

# 3. Check replica count
az containerapp replica list \
  --name ca-image-worker \
  --resource-group rg-image-pipeline \
  --output table
```

### Common problems

| Symptom | Cause | Fix |
|---------|-------|-----|
| `404` on `/api/upload` | Functions not registered | `az functionapp function list` empty → check `requirements.txt` has all 4 packages, republish with `--build remote` (Step 5.5) |
| Function list blank after publish | Incomplete `requirements.txt` | Must have all 4 packages; use `--build remote --verbose` to see full Oryx output |
| Only `azure-functions` installed by Oryx | Incomplete `api/requirements.txt` | Add `azure-servicebus`, `azure-storage-blob`, `azure-data-tables` |
| Worker crashes: `No module named 'PIL'` | Missing Pillow in `worker/requirements.txt` | Add `Pillow==10.2.0`, rebuild ACR image, redeploy with `--revision-suffix` |
| PIL error persists after fix | Cached old image still running | Use `--revision-suffix v2` (or higher) on `az containerapp update` |
| `images-output` stays empty | Worker crash on startup | Check `az containerapp logs show --tail 50` — missing Pillow is the most common cause |
| Service Bus `active` count grows, never drops | Worker not consuming | Check logs for crash; verify KEDA `namespace` and `queueName` match Step 7.3 |
| `debconf` warnings in ACR build log | No TTY during `apt-get` | Harmless — add `ENV DEBIAN_FRONTEND=noninteractive` to Dockerfile |
| `az functionapp logs tail` not found | Wrong CLI command | Use `az containerapp logs show` for worker; use Azure Portal → Log stream for Function App |
| CORS error in browser | SWA domain not in allowed origins | Re-run Step 8.5 with your exact `azurestaticapps.net` hostname |
| `outputUrl` missing in status response | Worker still processing | Keep polling — typical processing takes 3–15 s |
| Dead-letter messages accumulating | Exception in worker | Fix the bug, redeploy with new `--revision-suffix`, re-upload image |
| `403 Permission denied` on blob | Missing RBAC role | Assign `Storage Blob Data Contributor` to the Function's managed identity |

---

## 12. One-Shot Deploy Script

```bash
bash deploy.sh
```

Runs all steps in order: resource group → storage → Service Bus → Function App → ACR → Container Apps → KEDA. Prints the final API URL and writes it to `.function-url`.

> **Prerequisites:** Azure CLI authenticated, Docker installed, `azure-functions-core-tools@4` installed, any Python 3.9+ available locally.

---

## 13. Production Hardening

### Managed identity (replace connection strings)

```bash
az functionapp identity assign \
  --name fun-image-trigger \
  --resource-group rg-image-pipeline

FUNC_PRINCIPAL=$(az functionapp identity show \
  --name fun-image-trigger \
  --resource-group rg-image-pipeline \
  --query principalId --output tsv)

STORAGE_SCOPE=$(az storage account show \
  --name stgimgpipeline \
  --resource-group rg-image-pipeline \
  --query id --output tsv)

SB_SCOPE=$(az servicebus namespace show \
  --name sb-image-pipeline \
  --resource-group rg-image-pipeline \
  --query id --output tsv)

az role assignment create --assignee "$FUNC_PRINCIPAL" --role "Storage Blob Data Contributor"  --scope "$STORAGE_SCOPE"
az role assignment create --assignee "$FUNC_PRINCIPAL" --role "Storage Table Data Contributor" --scope "$STORAGE_SCOPE"
az role assignment create --assignee "$FUNC_PRINCIPAL" --role "Azure Service Bus Data Sender"  --scope "$SB_SCOPE"
```

Then replace `from_connection_string(...)` calls in `function_app.py` with `DefaultAzureCredential()`.

### CORS — update when switching to a custom domain

CORS is already locked to your SWA hostname from Step 8.5. Only run this when adding a custom domain:

```bash
az functionapp cors remove \
  --resource-group rg-image-pipeline \
  --name fun-image-trigger \
  --allowed-origins "https://$SWA_HOSTNAME"

az functionapp cors add \
  --resource-group rg-image-pipeline \
  --name fun-image-trigger \
  --allowed-origins "https://yourcustomdomain.com"
```

### Message TTL

```bash
az servicebus queue update \
  --name image-processing-queue \
  --namespace-name sb-image-pipeline \
  --resource-group rg-image-pipeline \
  --default-message-time-to-live P1D
```

### Blob lifecycle — auto-delete processed outputs after 7 days

```bash
az storage account management-policy create \
  --account-name stgimgpipeline \
  --resource-group rg-image-pipeline \
  --policy '{
    "rules": [{
      "name": "delete-old-outputs",
      "enabled": true,
      "type": "Lifecycle",
      "definition": {
        "filters": { "blobTypes": ["blockBlob"], "prefixMatch": ["images-output/"] },
        "actions": { "baseBlob": { "delete": { "daysAfterModificationGreaterThan": 7 } } }
      }
    }]
  }'
```

---

## 14. Tear Down

```bash
az group delete \
  --name rg-image-pipeline \
  --yes \
  --no-wait
```

Deletes everything: storage, Service Bus, Function App, Container Apps, ACR, and the Static Web App.

---

## Architecture Summary

```
Browser  (Azure Static Web Apps — https://<your-hostname>.azurestaticapps.net)
  │
  │  POST /api/upload  →  GET /api/status/{jobId}  (polls every 3 s)
  ▼
Azure Function App  (fun-image-trigger)
  ├─ upload()         Writes blob → images-input
  │                   Writes job record → Table Storage  (status: queued)
  │
  ├─ blob_trigger()   Fires on new blob in images-input
  │                   Reads job metadata → enqueues Service Bus message
  │
  └─ status()         Reads Table Storage
                      Returns SAS URL when status == "done"
  ▼
Service Bus Queue  (image-processing-queue)
  │  KEDA scales Container App: 0 → N replicas based on queue depth
  ▼
Container App Worker  (ca-image-worker)
  ├─ Downloads blob from images-input
  ├─ Applies operation: resize / grayscale / compress / watermark / original
  ├─ Uploads result → images-output
  └─ Updates Table Storage  (status: done, outputBlob, outputSize)

Azure Blob Storage  (stgimgpipeline)
  ├─ images-input/    raw uploads
  └─ images-output/   processed results, served via time-limited SAS URL

Azure Table Storage  (imagejobs table)
  └─ Job state:  queued → processing → done | error
```