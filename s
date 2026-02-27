import json
import requests
from datetime import datetime, timezone
from google.cloud import bigquery

# ====== CONFIG ======
PROJECT_ID = "seongon-483905"
DATASET_ID = "zalo_data"
TABLE_ID = "customer_inbox"
BQ_TABLE = f"{PROJECT_ID}.{DATASET_ID}.{TABLE_ID}"

# DÁN ACCESS TOKEN ZALO OA CỦA BẠN VÀO ĐÂY
ZALO_ACCESS_TOKEN = "e9gSPqnNjc-WdP9fG5ctQQITcs12JiqOkj2qQZzNsowYs9Dv9cluBOVIt4KTU9abZS3EIZbNdHMRmUfZ5ak0FQB6tK8RJQyxYC25P2Xm_3AYlBHuE2VZU9w0dd0V6VSAaexP0n8beq6leUaJ71Ml6gtHybCPHTS2hzQeIZLJsIFL-9OhKKhIK-lnZ2rOQFT9rzEf34e3XdBycFCDNo2sNzhkvmWzQv1NWEJE1M0eYWt2dw9hMng6EiUVzqz_A8TFt9dV6JirkMAaafmA51pfQ8UKiW1Y3Uq2vA-f2tfcuNRdgBW1GH_GGVRJ-aHtNDOxoUkkN75G-0NqwRLSUMpiBjtLjr0vQz4GjCcyKnSCxosFkBrJDXIMAP6andmc6f8wouZOUdz5jIJ-y_4XNLxKSiVE_tLVUgaGKtBL_HmmGKcqOm"

# DÁN OA_ID CỦA BẠN VÀO ĐÂY (OA ID = to_id trong tin nhắn khách)
OA_ID = "3311738708990848540"

ZALO_URL = "https://openapi.zalo.me/v2.0/oa/listrecentchat"


def to_bq_timestamp_from_ms(ms):
    """Convert epoch milliseconds -> ISO8601 UTC string for BigQuery TIMESTAMP."""
    if ms is None:
        return None
    try:
        ms = int(ms)
        dt = datetime.fromtimestamp(ms / 1000.0, tz=timezone.utc)
        return dt.isoformat()
    except Exception:
        return None


def main():
    if "PASTE_ACCESS_TOKEN_HERE" in ZALO_ACCESS_TOKEN:
        raise RuntimeError("Bạn chưa dán ZALO_ACCESS_TOKEN vào code.")

    if "PASTE_OA_ID_HERE" in OA_ID:
        raise RuntimeError("Bạn chưa dán OA_ID vào code (OA_ID chính là to_id trong tin nhắn khách).")

    # 1) Call Zalo API (count tối đa = 10)
    params = {"data": json.dumps({"offset": 0, "count": 10})}
    headers = {"access_token": ZALO_ACCESS_TOKEN}

    resp = requests.get(ZALO_URL, params=params, headers=headers, timeout=30)
    print("Zalo HTTP status:", resp.status_code)
    print("Zalo raw (first 300):", resp.text[:300])

    zalo_json = resp.json()

    if resp.status_code != 200:
        raise RuntimeError(f"Zalo API HTTP {resp.status_code}: {zalo_json}")

    if zalo_json.get("error") not in (None, 0):
        raise RuntimeError(
            f"Zalo API error={zalo_json.get('error')}, message={zalo_json.get('message')}"
        )

    items = zalo_json.get("data", []) or []
    print("Items:", len(items))

    if not items:
        print("No data from Zalo.")
        return

    # 2) Lọc chỉ tin nhắn KHÁCH inbox (không lấy tin nhắn OA gửi đi)
    rows = []
    skipped_outbound = 0

    for item in items:
        from_id = str(item.get("from_id")) if item.get("from_id") is not None else None

        # ✅ Bỏ qua tin nhắn OA gửi đi (mình trả lời)
        if from_id == str(OA_ID):
            skipped_outbound += 1
            continue

        time_ms = item.get("time")
        sent_time_str = item.get("sent_time")

        text = item.get("text")
        if text is None:
            text = item.get("message", "")

        row = {
            "timestamp": to_bq_timestamp_from_ms(time_ms),
            "sent_time_str": sent_time_str,
            "customer_id": from_id,
            "customer_name": item.get("from_display_name"),
            "message_id": str(item.get("message_id")) if item.get("message_id") is not None else None,
            "text": text,
            "raw_json": json.dumps(item, ensure_ascii=False),
        }
        rows.append(row)

    print("Skipped outbound (OA replies):", skipped_outbound)
    print("Rows to insert (customer inbox):", len(rows))

    if not rows:
        print("No customer inbox messages to insert.")
        return

    # 3) Insert BigQuery
    client = bigquery.Client()
    errors = client.insert_rows_json(BQ_TABLE, rows)

    if errors:
        raise RuntimeError(f"BigQuery insert errors: {errors}")

    print(f"✅ Inserted {len(rows)} customer inbox rows into {BQ_TABLE}")


if __name__ == "__main__":
    main()
