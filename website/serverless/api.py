"""GlutWorks forum writes, public page publishing and private cases."""
import base64
import json
import os
import re
import uuid
from datetime import datetime, timezone

import boto3
from boto3.dynamodb.conditions import Key
from boto3.dynamodb.types import TypeSerializer
from botocore.config import Config
from botocore.exceptions import ClientError

s3 = boto3.client("s3", config=Config(signature_version="s3v4"))
db = boto3.resource("dynamodb").Table(os.environ["TABLE"])
ddb = boto3.client("dynamodb")
bucket = os.environ["BUCKET"]
boards = {"general", "feedback", "announcements", "help", "community", "bulletin"}
cases = {"report", "appeal"}
size = 20
serializer = TypeSerializer()


class Refusal(Exception):
    def __init__(self, status, message):
        self.status, self.message = status, message


def require(ok, status, text):
    if not ok:
        raise Refusal(status, text)


def encode(obj):
    return json.dumps(obj, default=int, ensure_ascii=False, separators=(",", ":")).encode()


def row(pk, sk):
    return db.get_item(Key={"pk": pk, "sk": sk}, ConsistentRead=True).get("Item")


def put(item, condition="attribute_not_exists(pk)", **values):
    op = {"TableName": db.name, "Item": {k: serializer.serialize(v) for k, v in item.items()},
          "ConditionExpression": condition}
    if values:
        op["ExpressionAttributeValues"] = {":" + k: serializer.serialize(v) for k, v in values.items()}
    return {"Put": op}


def seq(i):
    return f"{i:09d}"


def field(data, key, limit):
    v = data.get(key)
    require(isinstance(v, str) and 0 < len(v.strip()) <= limit, 400, f"Check {key} (up to {limit} characters).")
    return v.strip()


def body_key(actor, request):
    return f"content/{actor}/{request}"


def save_once(key, value, mime):
    try:
        s3.put_object(Bucket=bucket, Key=key, Body=value, ContentType=mime, IfNoneMatch="*")
    except ClientError as e:
        if e.response["ResponseMetadata"]["HTTPStatusCode"] != 412:
            raise
        existing = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
        require(existing == value, 409, "This submission ID was already used. Refresh before resubmitting.")


def attachment(data, key):
    if not data:
        return ""
    require(isinstance(data, str) and len(data) <= 1400000, 400, "Choose a PNG or JPEG under 1 MiB.")
    try:
        raw = base64.b64decode(data, validate=True)
    except ValueError:
        raise Refusal(400, "Invalid image.")
    mime = "image/png" if raw.startswith(b"\x89PNG\r\n\x1a\n") else "image/jpeg" if raw.startswith(b"\xff\xd8\xff") else ""
    require(mime and len(raw) <= 1048576, 400, "Choose a PNG or JPEG under 1 MiB.")
    save_once(key + ".image", raw, mime)
    return key + ".image"


def topic_info(meta):
    return {k: meta[k] for k in ("id", "title", "board", "created", "locked", "count")}


def page_posts(meta, page, private=False):
    start = (page - 1) * size + 1
    rows = db.query(KeyConditionExpression=Key("pk").eq(meta["pk"]) &
                    Key("sk").between("p" + seq(start), "p" + seq(start + size - 1)), ConsistentRead=True)["Items"]
    result = []
    for r in rows:
        p = {k: r[k] for k in ("number", "name", "created", "staff")}
        if r.get("removed"):
            p["body"] = "Removed by a moderator."
        else:
            p["body"] = s3.get_object(Bucket=bucket, Key=r["bodyKey"])["Body"].read().decode()
            if private and r.get("image"):
                p["attachment"] = s3.generate_presigned_url("get_object", Params={
                    "Bucket": bucket, "Key": r["image"], "ResponseContentDisposition": "attachment"
                }, ExpiresIn=120)
        result.append(p)
    return result


def publish(path, render):
    # Compare the prior S3 version before reading the authoritative rows. A slow
    # publisher cannot replace a page that another writer published in the meantime.
    key = "site/data/" + path + ".json"
    for _ in range(6):
        try:
            etag = s3.head_object(Bucket=bucket, Key=key)["ETag"]
        except ClientError as e:
            if e.response["ResponseMetadata"]["HTTPStatusCode"] != 404:
                raise
            etag = None
        payload = encode(render())
        try:
            s3.put_object(Bucket=bucket, Key=key, Body=payload, ContentType="application/json",
                          CacheControl="public,max-age=0,s-maxage=10,must-revalidate",
                          **({"IfMatch": etag} if etag else {"IfNoneMatch": "*"}))
            return
        except ClientError as e:
            if e.response["ResponseMetadata"]["HTTPStatusCode"] not in (409, 412):
                raise
    raise RuntimeError("Public page changed during publication")


def project(meta):
    if meta["board"] not in boards:
        return
    pk, tid, board = meta["pk"], meta["id"], meta["board"]
    page = int(meta["changedPage"])
    publish(f"t/{tid}/{page}", lambda: {"posts": page_posts(row(pk, "meta"), page)})
    publish(f"t/{tid}/index", lambda: topic_info(row(pk, "meta")))
    boardpk = "board#" + board
    boardpage = (int(meta["position"]) - 1) // size + 1

    def board_data():
        first = (boardpage - 1) * size + 1
        pointers = db.query(KeyConditionExpression=Key("pk").eq(boardpk) &
                            Key("sk").between(seq(first), seq(first + size - 1)),
                            ConsistentRead=True, ScanIndexForward=False)["Items"]
        return {"topics": [topic_info(row("t#" + r["id"], "meta")) for r in pointers]}
    publish(f"b/{board}/{boardpage}", board_data)
    publish(f"b/{board}/index", lambda: {"count": row(boardpk, "meta")["count"]})


def groups(claim):
    if isinstance(claim, list):
        return claim
    return re.findall(r"[\w-]+", claim or "")


def handle(event):
    ctx = event["requestContext"]
    claims = ctx["authorizer"]["jwt"]["claims"]
    actor = claims["sub"]
    require(claims.get("token_use") == "access", 403, "Sign in again.")
    staff = "moderators" in groups(claims.get("cognito:groups"))
    route = event["rawPath"].removeprefix("/api/")
    method = ctx["http"]["method"]
    params = event.get("queryStringParameters") or {}
    if method == "GET" and route == "me":
        return {"moderator": staff}
    if method == "GET" and route == "cases":
        scope = "staff" if staff else actor
        before = params.get("before", "~")
        entries = db.query(KeyConditionExpression=Key("pk").eq("cases#" + scope) & Key("sk").lt(before),
                           ConsistentRead=True, ScanIndexForward=False, Limit=21)["Items"]
        return {"topics": [topic_info(row("t#" + e["id"], "meta")) for e in entries[:20]],
                "before": entries[19]["sk"] if len(entries) > 20 else ""}
    create = method == "POST" and route == "topics"
    if not create:
        match = re.fullmatch(r"topics/([0-9a-f]{32})(?:/(reply|moderate))?", route)
        require(match, 404, "Page not found.")
        tid, action = match.groups()
        pk = "t#" + tid
        meta = row(pk, "meta")
        require(meta and (meta["board"] in boards or meta["owner"] == actor or staff), 404, "Page not found.")
        if method == "GET" and not action:
            page = str(params.get("page", "1"))
            require(page.isdigit() and 1 <= int(page) <= (int(meta["count"]) + size - 1) // size, 400, "Invalid page.")
            return {**topic_info(meta), "posts": page_posts(meta, int(page), meta["board"] in cases)}
        require(method == "POST" and action in {"reply", "moderate"}, 404, "Page not found.")
    data = json.loads(event.get("body") or "{}")
    require(isinstance(data, dict), 400, "Invalid submission.")
    if not create and action == "moderate":
        require(staff, 403, "Moderator access required.")
        command = data.get("command")
        if command in ("lock", "unlock"):
            latest = db.update_item(Key={"pk": pk, "sk": "meta"}, UpdateExpression="SET #locked=:lock, #v=#v+:one",
                                    ExpressionAttributeNames={"#locked":"locked", "#v":"rev"},
                                    ExpressionAttributeValues={":lock": command == "lock", ":one": 1},
                                    ReturnValues="ALL_NEW")["Attributes"]
        else:
            n = data.get("number")
            require(command == "remove" and type(n) is int and 1 <= n <= meta["count"], 400, "Invalid moderation action.")
            post = row(pk, "p" + seq(n))
            post["removed"] = True
            latest = dict(meta, changedPage=(n-1)//size+1, rev=meta["rev"]+1)
            ddb.transact_write_items(TransactItems=[
                put(latest, "rev=:prev", prev=meta["rev"]), put(post, "attribute_exists(pk)")])
        project(latest)
        if command == "remove" and meta["board"] in boards:
            path = f"/data/t/{tid}/{latest['changedPage']}.json"
            boto3.client("cloudfront").create_invalidation(DistributionId=os.environ["DISTRIBUTION"],
                InvalidationBatch={"CallerReference": uuid.uuid4().hex, "Paths": {"Quantity": 1, "Items": [path]}})
        return {"id": tid}
    request = data.get("request")
    require(isinstance(request, str) and re.fullmatch("[0-9a-f]{32}", request), 400, "Invalid submission ID.")
    if create:
        tid = uuid.uuid5(uuid.NAMESPACE_URL, actor + "/" + request).hex
        pk = "t#" + tid
        board = data.get("board")
        require(board in boards | cases, 400, "Choose a board.")
        require(board != "announcements" or staff, 403, "Only moderators can publish announcements.")
    else:
        board = meta["board"]
    receipt = {"pk": "req#" + actor, "sk": request, "id": tid}
    existing = row(receipt["pk"], request)
    if existing:
        require(existing["id"] == tid, 409, "Submission already used.")
        return {"id": tid}
    require(create or not meta["locked"], 409, "This discussion is closed.")
    name = field(data, "name", 40) + " · " + actor[:6]
    text = field(data, "body", 8000)
    title = field(data, "title", 100) if create else meta["title"]
    require(not data.get("image") or board in cases, 400, "Evidence is available in private cases.")
    now = datetime.now(timezone.utc).isoformat(timespec="milliseconds")
    key = body_key(actor, request)
    image = attachment(data.get("image"), key)
    save_once(key, text.encode(), "text/plain; charset=utf-8")
    writes = [put(receipt)]
    if create:
        count = 1
        latest = {"pk": pk, "sk": "meta", "id": tid, "owner": actor, "created": now, "board": board,
                  "title": title, "locked": False, "rev": 1, "count": 1, "changedPage": 1}
        if board in boards:
            bp = "board#" + board
            counter = row(bp, "meta")
            position = int(counter["count"]) + 1 if counter else 1
            latest["position"] = position
            item = {"pk": bp, "sk": "meta", "count": position}
            writes.append(put(item, "#n=:prev", prev=position-1) if counter else put(item))
            if counter:
                op = writes[-1]["Put"]
                op["ExpressionAttributeNames"] = {"#n": "count"}
            writes.append(put({"pk": bp, "sk": seq(position), "id": tid}))
        else:
            for scope in (actor, "staff"):
                writes.append(put({"pk": "cases#" + scope, "sk": now + "#" + tid, "id": tid}))
        writes.append(put(latest))
    else:
        count = int(meta["count"]) + 1
        latest = dict(meta, rev=meta["rev"]+1, count=count, changedPage=(count-1)//size+1)
        writes.append(put(latest, "rev=:prev", prev=meta["rev"]))
    writes.append(put({"pk": pk, "sk": "p" + seq(count), "number": count, "bodyKey": key,
                       "image": image, "name": name, "staff": staff, "created": now}))
    ddb.transact_write_items(TransactItems=writes)
    project(latest)
    return {"id": tid}


def handler(event, context):
    if "Records" in event:
        from boto3.dynamodb.types import TypeDeserializer
        decode = TypeDeserializer()
        for record in event["Records"]:
            image = record["dynamodb"].get("NewImage", {})
            if "changedPage" in image:
                project({k: decode.deserialize(v) for k, v in image.items()})
        return
    try:
        status, body = 200, handle(event)
    except Refusal as err:
        status, body = err.status, {"error": err.message}
    except (ValueError, TypeError):
        status, body = 400, {"error": "Invalid request."}
    except ClientError as err:
        if err.response["Error"]["Code"] != "TransactionCanceledException":
            raise
        status, body = 409, {"error": "Another post arrived. Please submit again."}
    return {"statusCode": status, "headers": {"Content-Type": "application/json", "Cache-Control": "no-store"},
            "body": encode(body).decode()}
