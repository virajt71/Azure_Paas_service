import azure.functions as func
import logging
import json
import os
import uuid
from datetime import datetime, timedelta, timezone

from azure.servicebus import ServiceBusClient, ServiceBusMessage
from azure.storage.blob import BlobServiceClient, generate_blob_sas, BlobSasPermissions
from azure.data.tables import TableServiceClient

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)

SERVICE_BUS_CONN_STR = os.environ["SERVICE_BUS_CONN_STR"]
STORAGE_CONN_STR      = os.environ["STORAGE_CONN_STR"]
STORAGE_ACCOUNT_NAME  = os.environ["STORAGE_ACCOUNT_NAME"]
STORAGE_ACCOUNT_KEY   = os.environ["STORAGE_ACCOUNT_KEY"]
QUEUE_NAME        = "image-processing-queue"
INPUT_CONTAINER   = "images-input"
OUTPUT_CONTAINER  = "images-output"
TABLE_NAME        = "imagejobs"

CORS_HEADERS = {
    "Access-Control-Allow-Origin":  "*",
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
    if req.method == "OPTIONS":
        return func.HttpResponse(status_code=200, headers=CORS_HEADERS)

    logging.info("POST /api/upload received")

    try:
        files = req.files.getlist("images")
        if not files:
            return func.HttpResponse(
                json.dumps({"error": "No images provided"}),
                status_code=400, headers=CORS_HEADERS
            )

        operation = req.form.get("operation", "original")
        fmt       = req.form.get("format", "jpg")
        width     = req.form.get("width", "1200")
        file      = files[0]

        job_id    = str(uuid.uuid4())
        blob_name = f"{job_id}_{file.filename}"

        # ── 1. Upload raw image to images-input ───────────────────────────
        blob_service = BlobServiceClient.from_connection_string(STORAGE_CONN_STR)
        blob_service.get_blob_client(
            container=INPUT_CONTAINER, blob=blob_name
        ).upload_blob(
            file.stream.read(),
            metadata={
                "jobId":     job_id,
                "operation": operation,
                "format":    fmt,
                "width":     width,
            }
        )
        logging.info(f"Uploaded {blob_name} to {INPUT_CONTAINER}")

        # ── 2. Write job record to Table Storage (status = queued) ────────
        table_svc = TableServiceClient.from_connection_string(STORAGE_CONN_STR)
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
            status_code=200, headers=CORS_HEADERS
        )

    except Exception as exc:
        logging.error(f"Upload error: {exc}")
        return func.HttpResponse(
            json.dumps({"error": str(exc)}),
            status_code=500, headers=CORS_HEADERS
        )


# ─────────────────────────────────────────────────────────
# GET /api/status/{jobId}
# Returns: { status, outputUrl?, outputSize?, message? }
#   status: "queued" | "processing" | "done" | "error"
# ─────────────────────────────────────────────────────────
@app.route(route="status/{jobId}", methods=["GET", "OPTIONS"])
def status(req: func.HttpRequest) -> func.HttpResponse:
    if req.method == "OPTIONS":
        return func.HttpResponse(status_code=200, headers=CORS_HEADERS)

    job_id = req.route_params.get("jobId")
    logging.info(f"GET /api/status/{job_id}")

    try:
        table_svc = TableServiceClient.from_connection_string(STORAGE_CONN_STR)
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
                account_key=STORAGE_ACCOUNT_KEY,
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
            json.dumps(payload), status_code=200, headers=CORS_HEADERS
        )

    except Exception as exc:
        logging.error(f"Status error: {exc}")
        return func.HttpResponse(
            json.dumps({"error": str(exc)}),
            status_code=500, headers=CORS_HEADERS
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
    connection="AzureWebJobsStorage"
)
def blob_trigger(myblob: func.InputStream):
    logging.info(f"Blob trigger: {myblob.name} ({myblob.length} bytes)")

    try:
        blob_service = BlobServiceClient.from_connection_string(STORAGE_CONN_STR)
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

        with ServiceBusClient.from_connection_string(SERVICE_BUS_CONN_STR) as sb:
            with sb.get_queue_sender(QUEUE_NAME) as sender:
                sender.send_messages(ServiceBusMessage(message))
                logging.info(f"Enqueued job for: {myblob.name.split('/')[-1]}")

    except Exception as exc:
        logging.error(f"Blob trigger error: {exc}")
        raise
