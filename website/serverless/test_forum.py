"""Run locally with moto[s3,dynamodb]. No AWS credentials or network access needed."""
import base64
import json
import os
import unittest
import uuid
from unittest.mock import patch

import boto3
from moto import mock_aws


@mock_aws
class ForumTest(unittest.TestCase):
    def setUp(self):
        os.environ.update(AWS_DEFAULT_REGION="us-east-1", TABLE="forum", BUCKET="glutworks-test-bucket", DISTRIBUTION="test")
        import api
        self.api = api
        # Each moto mock gets a new client and fresh tables.
        api.s3 = boto3.client("s3")
        api.ddb = boto3.client("dynamodb")
        api.db = boto3.resource("dynamodb").create_table(TableName="forum", BillingMode="PAY_PER_REQUEST",
            KeySchema=[{"AttributeName": k, "KeyType": t} for k,t in [("pk","HASH"),("sk","RANGE")]],
            AttributeDefinitions=[{"AttributeName": k,"AttributeType":"S"} for k in ("pk","sk")])
        api.s3.create_bucket(Bucket=api.bucket)

    def call(self, actor, method, path, data=None, staff=False, expect=200, query=None):
        claims = {"sub": actor, "token_use": "access", "cognito:groups": "[moderators]" if staff else "[]"}
        result = self.api.handler({"rawPath": "/api/" + path, "requestContext": {"authorizer": {"jwt": {"claims": claims}},
                                  "http": {"method": method}}, "body": json.dumps(data), "queryStringParameters": query}, None)
        self.assertEqual(result["statusCode"], expect, result)
        return json.loads(result["body"])

    def message(self, board, title="Topic", body="Example"):
        return dict(name="Citizen", title=title, body=body, board=board, request=uuid.uuid4().hex)

    def read_page(self, path):
        return json.loads(self.api.s3.get_object(Bucket=self.api.bucket, Key="site/data/" + path + ".json")["Body"].read())

    def test_public_and_moderation(self):
        data = self.message("help")
        tid = self.call("one", "POST", "topics", data)["id"]
        self.assertEqual(self.call("one", "POST", "topics", data)["id"], tid)
        self.assertEqual(self.read_page("b/help/1")["topics"][0]["id"],tid)
        path = "topics/" + tid
        reply = self.message("help", body="A reply")
        self.call("two","POST",path+"/reply",reply)
        self.call("two","POST",path+"/reply",reply)
        self.assertEqual(self.read_page(f"t/{tid}/1")["posts"][1]["body"], "A reply")
        self.call("two","POST",path+"/moderate",{"command":"lock"},expect=403)
        self.call("mod","POST",path+"/moderate",{"command":"lock"},staff=True)
        self.call("two","POST",path+"/reply",self.message("help"),expect=409)
        with patch.object(self.api.boto3,"client"):
            self.call("mod","POST",path+"/moderate",{"command":"remove","number":2},staff=True)
        self.assertEqual(self.read_page(f"t/{tid}/1")["posts"][1]["body"], "Removed by a moderator.")
        self.call("two","POST","topics",self.message("announcements"),expect=403)

    def test_case_scoping(self):
        for board in ["report", "appeal"]:
            data = self.message(board)
            data["image"] = base64.b64encode(b"\x89PNG\r\n\x1a\ntest").decode()
            tid = self.call("one","POST","topics",data)["id"]
            path = "topics/"+tid
            self.call("two","GET",path,expect=404)
            self.call("two","POST",path+"/reply",self.message(board),expect=404)
            self.assertFalse(self.call("two","GET","cases")["topics"])
            self.assertIn(tid, [t["id"] for t in self.call("mod","GET","cases",staff=True)["topics"]])
            self.call("mod","POST",path+"/reply",self.message(board),staff=True)
            self.assertIn("attachment",self.call("one","GET",path)["posts"][0])
        public = self.api.s3.list_objects_v2(Bucket=self.api.bucket, Prefix="site/")
        self.assertEqual(public["KeyCount"],0)


if __name__ == "__main__":
    unittest.main()
