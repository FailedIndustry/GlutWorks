import base64
import gzip
import json
import traceback
import urllib.request

import boto3
from botocore.exceptions import ClientError

# The build embeds this checkout's static content without staging an S3 release.
bundle = "__BUNDLE__"


def handler(event, context):
    props = event["ResourceProperties"]
    status, reason = "SUCCESS", "Site installed"
    try:
        if event["RequestType"] != "Delete":
            files = json.loads(gzip.decompress(base64.b64decode(bundle)))
            config = json.loads(files["config.json"][1])
            config.update(client=props["Client"], auth=props["Auth"], origin=props["Origin"])
            files["config.json"][1] = json.dumps(config)
            s3 = boto3.client("s3")
            # Update the entry point after its referenced assets are available.
            for name in sorted(files, key=lambda name: name == "index.html"):
                mime, text = files[name]
                s3.put_object(Bucket=props["Bucket"], Key="site/" + name, Body=text.encode(),
                              ContentType=mime, CacheControl="public,max-age=0,s-maxage=30")
            for board in ("general", "feedback", "announcements", "help", "community", "bulletin"):
                try:
                    s3.put_object(Bucket=props["Bucket"], Key=f"site/data/b/{board}/index.json",
                                  Body=b'{"count":0}', ContentType="application/json", IfNoneMatch="*",
                                  CacheControl="public,max-age=0,s-maxage=10,must-revalidate")
                except ClientError as err:
                    if err.response["ResponseMetadata"]["HTTPStatusCode"] != 412:
                        raise
    except Exception as exc:
        traceback.print_exc()
        status, reason = "FAILED", str(exc)[:450]
    response = {"Status": status, "Reason": reason, "PhysicalResourceId": "glutworks-site-" + props["Bucket"],
                **{k: event[k] for k in ("StackId", "RequestId", "LogicalResourceId")}}
    body = json.dumps(response).encode()
    req = urllib.request.Request(event["ResponseURL"], data=body, headers={"Content-Type": ""}, method="PUT")
    with urllib.request.urlopen(req, timeout=15) as result:
        result.read()
