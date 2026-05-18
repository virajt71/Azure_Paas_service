import azure.functions as func
import logging
import json
import os
import uuid
from datetime import datetime, timedelta, timezone

from azure.servicebus import ServiceBusClient, ServiceBusMessage
from azure.storage.blob import BlobServiceClient, generate_blob_sas, BlobSasPermissions
from azure.data.tables import TableServiceClient
from azure.identity import DefaultAzureCredential

app = func.FunctionApp(http_auth_level=func.AuthLevel.FUNCTION)

SERVICE_BUS_NAMESPACE = os.environ["SERVICE_BUS_NAMESPACE"]
STORAGE_ACCOUNT_URL   = os.environ["STORAGE_ACCOUNT_URL"]
TABLE_ACCOUNT_URL     = os.environ["TABLE_ACCOUNT_URL"]
STORAGE_ACCOUNT_NAME  = os.environ["STORAGE_ACCOUNT_NAME"]
ALLOWED_ORIGINS       = [o.strip() for o in os.environ.get("ALLOWED_ORIGINS", "*").split(",")]
QUEUE_NAME        = "image-processing-queue"
INPUT_CONTAINER   = "images-input"
OUTPUT_CONTAINER  = "images-output"
TABLE_NAME        = "imagejobs"
MAX_FILE_SIZE     = 25 * 1024 * 1024  # 25 MB
ALLOWED_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".tiff", ".bmp"}

def get_cors_headers(origin):
    allowed_origin = "*"
    if origin in ALLOWED_ORIGINS:
        allowed_origin = origin
    elif "*" in ALLOWED_ORIGINS:
        allowed_origin = "*"
    else:
        # If origin not allowed, we still need to return something or browser blocks it.
        # But here we want to be restrictive.
        allowed_origin = ALLOWED_ORIGINS[0] if ALLOWED_ORIGINS else ""

    return {
        "Access-Control-Allow-Origin":  allowed_origin,
        "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
        "Access-Control-Allow-Headers": "Content-Type",
        "Content-Type": "application/json",
    }

# ─────────────────────────────────────────────────────────
# POST /api/upload
# Accepts: multipart/form-data { images, operation, format, width }
# Returns: { jobId }
# ─────────────────────────────────────────────────────────
@app.route(route="upload", methods=["POST", "OPTIONS"])
def upload(req: func.HttpRequest) -> func.HttpResponse:
    origin = req.headers.get("Origin")
    cors_headers = get_cors_headers(origin)

    if req.method == "OPTIONS":
        return func.HttpResponse(status_code=200, headers=cors_headers)

    logging.info("POST /api/upload received")

    try:
        files = req.files.getlist("images")
        if not files:
            return func.HttpResponse(
                json.dumps({"error": "No images provided"}),
                status_code=400, headers=cors_headers
            )

        file = files[0]
        filename = file.filename.lower()
        if not any(filename.endswith(ext) for ext in ALLOWED_EXTENSIONS):
            return func.HttpResponse(
                json.dumps({"error": f"Unsupported file type. Allowed: {', '.join(ALLOWED_EXTENSIONS)}"}),
                status_code=400, headers=cors_headers
            )

        file_content = file.stream.read()
        if len(file_content) > MAX_FILE_SIZE:
            return func.HttpResponse(
                json.dumps({"error": f"File too large. Max: {MAX_FILE_SIZE // (1024*1024)}MB"}),
                status_code=413, headers=cors_headers
            )

        operation = req.form.get("operation", "original")
        fmt       = req.form.get("format", "jpg")
        width     = req.form.get("width", "1200")
        file      = files[0]

        job_id    = str(uuid.uuid4())
        blob_name = f"{job_id}_{file.filename}"

        # ── 1. Upload raw image to images-input ───────────────────────────
        blob_service = BlobServiceClient(STORAGE_ACCOUNT_URL, credential=DefaultAzureCredential())
        blob_service.get_blob_client(
            container=INPUT_CONTAINER, blob=blob_name
        ).upload_blob(
            file_content,
            metadata={
                "jobId":     job_id,
                "operation": operation,
                "format":    fmt,
                "width":     width,
            }
        )
        logging.info(f"Uploaded {blob_name} to {INPUT_CONTAINER}")

        # ── 2. Write job record to Table Storage (status = queued) ────────
        table_svc = TableServiceClient(TABLE_ACCOUNT_URL, credential=DefaultAzureCredential())
        tbl = table_svc.get_table_client(TABLE_NAME)
        try:
            tbl.create_table()
        except Exception:
            pass  # table already exists

        tbl.upsert_entity({
            "PartitionKey":      "jobs",
            "RowKey":            job_id,
            "status":            "queued",
            "blobName":          blob_name,
            "operation":         operation,
            "format":            fmt,
            "width":             width,
            "originalFilename":  file.filename,
        })
        logging.info(f"Job {job_id} recorded as queued")

        return func.HttpResponse(
            json.dumps({"jobId": job_id}),
            status_code=200, headers=cors_headers
        )

    except Exception as exc:
        logging.error(f"Upload error: {exc}", exc_info=True)
        return func.HttpResponse(
            json.dumps({"error": "An internal error occurred while uploading the image"}),
            status_code=500, headers=cors_headers
        )


# ─────────────────────────────────────────────────────────
# GET /api/status/{jobId}
# Returns: { status, outputUrl?, outputSize?, message? }
#   status: "queued" | "processing" | "done" | "error"
# ─────────────────────────────────────────────────────────
@app.route(route="status/{jobId}", methods=["GET", "OPTIONS"])
def status(req: func.HttpRequest) -> func.HttpResponse:
    origin = req.headers.get("Origin")
    cors_headers = get_cors_headers(origin)

    if req.method == "OPTIONS":
        return func.HttpResponse(status_code=200, headers=cors_headers)

    job_id = req.route_params.get("jobId")
    logging.info(f"GET /api/status/{job_id}")

    try:
        credential = DefaultAzureCredential()
        blob_service = BlobServiceClient(STORAGE_ACCOUNT_URL, credential=credential)
        table_svc = TableServiceClient(TABLE_ACCOUNT_URL, credential=credential)
        entity = table_svc.get_table_client(TABLE_NAME).get_entity(
            partition_key="jobs", row_key=job_id
        )

        job_status = entity.get("status", "queued")
        payload = {"status": job_status}

        if job_status == "done":
            output_blob = entity["outputBlob"]
            sas = generate_blob_sas(
                account_name=STORAGE_ACCOUNT_NAME,
                container_name=OUTPUT_CONTAINER,
                blob_name=output_blob,
                user_delegation_key=blob_service.get_user_delegation_key(
                    key_start_time=datetime.now(timezone.utc),
                    key_expiry_time=datetime.now(timezone.utc) + timedelta(hours=1)
                ),
                permission=BlobSasPermissions(read=True),
                expiry=datetime.now(timezone.utc) + timedelta(hours=1),
            )
            payload["outputUrl"]  = (
                f"https://{STORAGE_ACCOUNT_NAME}.blob.core.windows.net"
                f"/{OUTPUT_CONTAINER}/{output_blob}?{sas}"
            )
            payload["outputSize"] = entity.get("outputSize", 0)

        elif job_status == "error":
            payload["message"] = entity.get("errorMessage", "Processing failed")

        return func.HttpResponse(
            json.dumps(payload), status_code=200, headers=cors_headers
        )

    except Exception as exc:
        logging.error(f"Status error: {exc}", exc_info=True)
        return func.HttpResponse(
            json.dumps({"error": "An internal error occurred while fetching the job status"}),
            status_code=500, headers=cors_headers
        )


# ─────────────────────────────────────────────────────────
# Blob trigger → Service Bus
# Fires when a new blob lands in images-input.
# Reads the metadata written by the upload function so the
# worker knows which operation/format to apply.
# ─────────────────────────────────────────────────────────
@app.blob_trigger(
    arg_name="myblob",
    path=f"{INPUT_CONTAINER}/{{name}}",
    connection="STORAGE_ACCOUNT"
)
def blob_trigger(myblob: func.InputStream):
    logging.info(f"Blob trigger: {myblob.name} ({myblob.length} bytes)")

    try:
        blob_service = BlobServiceClient(STORAGE_ACCOUNT_URL, credential=DefaultAzureCredential())
        props = blob_service.get_blob_client(
            container=INPUT_CONTAINER,
            blob=myblob.name.split("/")[-1]
        ).get_blob_properties()
        meta = props.metadata or {}

        message = json.dumps({
            "blobName":        myblob.name.split("/")[-1],
            "jobId":           meta.get("jobId", ""),
            "operation":       meta.get("operation", "original"),
            "format":          meta.get("format", "jpg"),
            "width":           int(meta.get("width", 1200)),
            "inputContainer":  INPUT_CONTAINER,
            "outputContainer": OUTPUT_CONTAINER,
        })

        sb_fqdn = f"{SERVICE_BUS_NAMESPACE}.servicebus.windows.net"
        with ServiceBusClient(sb_fqdn, credential=DefaultAzureCredential()) as sb:
            with sb.get_queue_sender(QUEUE_NAME) as sender:
                sender.send_messages(ServiceBusMessage(message))
                logging.info(f"Enqueued job for: {myblob.name.split('/')[-1]}")

    except Exception as exc:
        logging.error(f"Blob trigger error: {exc}")
        raise
