# ImageFlow - Technical Architecture Overview

## What It Is

ImageFlow is a serverless, event-driven image processing pipeline built entirely on Azure PaaS services. Users upload an image via a static web frontend, choose an operation (resize, grayscale, compress, watermark, or passthrough), and receive a time-limited download URL once processing completes. No servers are managed directly - every component scales automatically, including to zero.

---

## Architecture at a Glance

```
Browser (Azure Static Web Apps)
    │
    │  POST /api/upload          GET /api/status/{jobId}
    ▼                                      ▲
Azure Function App ──────────────────────────────────────────
    │  upload()       → Blob Storage (images-input)
    │                 → Table Storage (status: queued)
    │
    │  blob_trigger() → Service Bus Queue
    │
    │  status()       ← Table Storage
    │                 ← generates SAS URL (images-output)
    ▼
Service Bus Queue  [KEDA watches queue depth]
    ▼
Container App Worker (ca-image-worker)
    │  Downloads blob → processes image → uploads result
    └─ Updates Table Storage (status: done | error)
```

---

## Component Breakdown

### 1. Frontend - Azure Static Web Apps
A single `index.html` file served from Azure's global CDN. It handles file selection, drag-and-drop, operation configuration, and polls `/api/status/{jobId}` every 3 seconds until the job reaches `done` or `error`. The API base URL is configurable via `window.IMAGEFLOW_API_BASE` at runtime.

### 2. API Layer - Azure Functions (Python 3.11, Consumption Plan)

Three functions run in a single `function_app.py`:

| Function | Trigger | Responsibility |
|---|---|---|
| `upload` | HTTP POST | Accepts `multipart/form-data`, writes raw image to `images-input` blob container with job metadata, creates a job record in Table Storage with `status: queued`, returns `{ jobId }` |
| `blob_trigger` | Blob created in `images-input` | Reads blob metadata (operation, format, width), serialises a JSON message, sends it to the Service Bus queue |
| `status` | HTTP GET | Reads the job entity from Table Storage; if `done`, generates a 1-hour SAS URL for the output blob and returns it |

The upload function intentionally splits responsibility - HTTP ingestion is decoupled from message dispatch via the blob trigger. This makes the upload response fast and keeps retry logic in the queue layer.

### 3. Message Bus - Azure Service Bus (Standard SKU)

The queue `image-processing-queue` acts as the durable handoff between the Function App and the worker. Key settings:

- `--max-delivery-count 5` - messages are dead-lettered after 5 failed processing attempts
- `--lock-duration PT1M` - the worker has 60 seconds to complete before the message becomes visible again
- KEDA monitors active message count to drive replica scaling

### 4. Worker - Azure Container App (Python 3.11, Docker)

A long-running Python process (`worker.py`) that loops on `ServiceBusClient.receive_messages()`. For each message it:

1. Updates Table Storage → `status: processing`
2. Downloads the raw blob from `images-input`
3. Applies the requested Pillow operation (resize with LANCZOS, grayscale, JPEG/WebP quality compression, RGBA watermark compositing, or passthrough)
4. Handles the JPEG alpha-channel edge case - RGBA/P mode images are flattened onto a white background before saving
5. Uploads the result to `images-output`
6. Updates Table Storage → `status: done` with `outputBlob` and `outputSize`
7. Calls `complete_message()` - on exception, also completes (avoiding infinite requeue) and marks the job `error`

The worker image is built in Azure Container Registry via `az acr build`, requiring no local Docker daemon.

### 5. Autoscaler - KEDA (Kubernetes Event-Driven Autoscaling)

Container Apps' built-in KEDA integration scales the worker based on Service Bus queue depth:

- `activationMessageCount: 1` - wake from zero replicas on the first queued message
- `messageCount: 5` - add one replica per 5 active messages, up to `max-replicas: 10`
- `min-replicas: 0` - the worker incurs zero compute cost when the queue is empty

### 6. Storage - Azure Blob Storage + Table Storage (single account)

| Container / Table | Purpose |
|---|---|
| `images-input` | Raw uploaded images, with job metadata attached as blob metadata |
| `images-output` | Processed results, referenced by job entity; served via SAS URL |
| `imagejobs` (Table) | Job state machine: `queued → processing → done \| error` |

A separate storage account (`stgfunruntime`) is used exclusively for the Azure Functions runtime - an Azure best practice that isolates function host state from application data.

---

## Data & Control Flow (end-to-end)

```
1. User uploads image + options via browser
2. POST /api/upload → image lands in images-input, job row created (queued)
3. Blob trigger fires → message enqueued on Service Bus
4. KEDA detects message → scales worker from 0 → 1 replicas
5. Worker dequeues message → marks job (processing)
6. Worker downloads blob, runs Pillow transform, uploads result
7. Worker marks job (done), stores outputBlob name + byte size
8. Browser poll hits GET /api/status/{jobId} → receives SAS URL
9. User downloads processed image directly from Blob Storage
```

---

## Security & Operational Notes

- **CORS** is initially opened to `*` during deployment, then locked to the exact SWA hostname (`https://<name>.azurestaticapps.net`) once it is known.
- **Output URLs** are time-limited SAS tokens (1-hour expiry) - the raw blob is never publicly accessible.
- **Secrets** (connection strings) are passed to the Container App as named secrets and referenced via `secretref:` in environment variables - they never appear in plain env vars.
- **Dead-letter queue** captures messages that fail 5 consecutive processing attempts, preventing poison messages from blocking the queue indefinitely.
- **Managed identity** upgrade path exists: replace `from_connection_string()` calls with `DefaultAzureCredential()` and assign `Storage Blob Data Contributor`, `Storage Table Data Contributor`, and `Azure Service Bus Data Sender` roles to the Function's system identity.

---

## Deployment Model

All infrastructure is provisioned via Azure CLI. A parallel deploy script (`parallel_deployment.sh`) groups independent resources and launches them concurrently:

- **Group A** (parallel): main storage, function storage, Service Bus, ACR, Static Web App
- **Group B** (parallel, after A): ACR image build, Container Apps environment, blob containers
- **Group C** (parallel, after B): Function App create+deploy, Container App create, SWA frontend deploy
- **Group D** (sequential): KEDA scale rule, CORS lockdown

Teardown is a single command: `az group delete --name rg-image-pipeline --yes`.