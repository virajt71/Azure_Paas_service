"""
ImageFlow — Container App Worker
Consumes Service Bus messages, processes images with Pillow,
writes results to images-output, and updates job status in Table Storage.
"""

import os
import json
import logging
from io import BytesIO

from azure.servicebus import ServiceBusClient
from azure.storage.blob import BlobServiceClient
from azure.data.tables import TableServiceClient
from azure.identity import DefaultAzureCredential
from PIL import Image, ImageDraw, ImageFont, ImageFilter

# Security: Limit maximum pixels to prevent decompression bombs (e.g. 100MP)
Image.MAX_IMAGE_PIXELS = 100_000_000

SERVICE_BUS_NAMESPACE = os.environ["SERVICE_BUS_NAMESPACE"]
STORAGE_ACCOUNT_URL   = os.environ["STORAGE_ACCOUNT_URL"]
TABLE_ACCOUNT_URL     = os.environ["TABLE_ACCOUNT_URL"]
STORAGE_ACCOUNT_NAME  = os.environ["STORAGE_ACCOUNT_NAME"]
QUEUE_NAME           = "image-processing-queue"
TABLE_NAME           = "imagejobs"

PIL_FORMAT = {
    "jpg":  "JPEG",
    "jpeg": "JPEG",
    "png":  "PNG",
    "webp": "WEBP",
}


# ─────────────────────────────────────────────────────────
# Image operations
# ─────────────────────────────────────────────────────────

def _to_rgb_if_needed(img: Image.Image, fmt: str) -> Image.Image:
    """JPEG cannot store alpha; convert to RGB when needed."""
    if fmt in ("jpg", "jpeg") and img.mode in ("RGBA", "LA", "P"):
        background = Image.new("RGB", img.size, (255, 255, 255))
        if img.mode == "P":
            img = img.convert("RGBA")
        if img.mode in ("RGBA", "LA"):
            background.paste(img, mask=img.split()[-1])
        return background
    return img


def op_resize(img: Image.Image, width: int) -> Image.Image:
    if img.width <= width:
        return img
    ratio  = width / img.width
    height = int(img.height * ratio)
    return img.resize((width, height), Image.LANCZOS)


def op_grayscale(img: Image.Image) -> Image.Image:
    return img.convert("L").convert("RGB")  # keep 3-channel so JPEG saves fine


def op_compress(img: Image.Image) -> Image.Image:
    return img  # quality handled at save time


def op_watermark(img: Image.Image) -> Image.Image:
    rgba = img.convert("RGBA")
    overlay = Image.new("RGBA", rgba.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)

    text     = "ImageFlow"
    font_size = max(24, rgba.width // 20)

    try:
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", font_size)
    except OSError:
        font = ImageFont.load_default()

    # Centre the text
    bbox = draw.textbbox((0, 0), text, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    x = (rgba.width  - tw) // 2
    y = (rgba.height - th) // 2

    # Shadow for legibility
    draw.text((x + 2, y + 2), text, font=font, fill=(0, 0, 0, 80))
    draw.text((x, y),         text, font=font, fill=(255, 255, 255, 140))

    return Image.alpha_composite(rgba, overlay)


def process_image(image_bytes: bytes, operation: str, fmt: str, width: int) -> bytes:
    img = Image.open(BytesIO(image_bytes))

    if operation == "resize":
        img = op_resize(img, width)

    elif operation == "grayscale":
        img = op_grayscale(img)

    elif operation == "compress":
        img = op_compress(img)
        img = op_resize(img, min(width, img.width))  # optional downscale too

    elif operation == "watermark":
        img = op_watermark(img)

    # "original" — no transformation

    img = _to_rgb_if_needed(img, fmt)

    output    = BytesIO()
    pil_fmt   = PIL_FORMAT.get(fmt, "JPEG")
    save_kwargs: dict = {}

    if pil_fmt == "JPEG":
        save_kwargs["quality"]  = 55 if operation == "compress" else 88
        save_kwargs["optimize"] = True
    elif pil_fmt == "WEBP":
        save_kwargs["quality"]  = 60 if operation == "compress" else 85

    img.save(output, format=pil_fmt, **save_kwargs)
    return output.getvalue()


# ─────────────────────────────────────────────────────────
# Table Storage helpers
# ─────────────────────────────────────────────────────────

def update_job(table_svc: TableServiceClient, job_id: str, **fields):
    if not job_id:
        return
    tbl = table_svc.get_table_client(TABLE_NAME)
    entity = {"PartitionKey": "jobs", "RowKey": job_id}
    entity.update(fields)
    tbl.upsert_entity(entity)


# ─────────────────────────────────────────────────────────
# Main loop
# ─────────────────────────────────────────────────────────

def main():
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(message)s"
    )

    credential = DefaultAzureCredential()
    blob_svc  = BlobServiceClient(STORAGE_ACCOUNT_URL, credential=credential)
    table_svc = TableServiceClient(TABLE_ACCOUNT_URL, credential=credential)

    logging.info("Worker started — listening on Service Bus queue…")

    sb_fqdn = f"{SERVICE_BUS_NAMESPACE}.servicebus.windows.net"
    with ServiceBusClient(sb_fqdn, credential=credential) as sb:
        receiver = sb.get_queue_receiver(QUEUE_NAME)

        while True:
            messages = receiver.receive_messages(
                max_message_count=10, max_wait_time=30
            )
            for msg in messages:
                payload   = json.loads(str(msg))
                blob_name = payload["blobName"]
                job_id    = payload.get("jobId", "")
                operation = payload.get("operation", "original")
                fmt       = payload.get("format", "jpg").lower()
                width     = int(payload.get("width", 1200))

                logging.info(
                    f"Processing | job={job_id} blob={blob_name} "
                    f"op={operation} fmt={fmt} w={width}"
                )

                try:
                    update_job(table_svc, job_id, status="processing")

                    # Download
                    raw = blob_svc.get_blob_client(
                        container=payload["inputContainer"], blob=blob_name
                    ).download_blob().readall()

                    # Process
                    result = process_image(raw, operation, fmt, width)

                    # Upload output — keep original name, swap extension
                    base_name  = blob_name.rsplit(".", 1)[0]   # strip original ext
                    ext        = "jpg" if fmt in ("jpg", "jpeg") else fmt
                    output_blob = f"processed_{base_name}.{ext}"

                    blob_svc.get_blob_client(
                        container=payload["outputContainer"],
                        blob=output_blob
                    ).upload_blob(result, overwrite=True)

                    update_job(
                        table_svc, job_id,
                        status="done",
                        outputBlob=output_blob,
                        outputSize=len(result),
                    )

                    receiver.complete_message(msg)
                    logging.info(
                        f"Done | {output_blob} ({len(result) / 1024:.1f} KB)"
                    )

                except Exception as exc:
                    logging.error(f"Error processing {blob_name}: {exc}", exc_info=True)
                    update_job(table_svc, job_id, status="error", errorMessage=str(exc))
                    receiver.complete_message(msg)   # don't re-queue; dead-letter manually


if __name__ == "__main__":
    main()
