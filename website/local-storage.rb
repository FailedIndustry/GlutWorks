# Local-only MinIO. The same discourse:acl object tag gates public media on AWS.
require "aws-sdk-s3"

endpoint = "http://127.0.0.1:4090"
bucket = "glutworks-media"
password = ENV.fetch("MINIO_ROOT_PASSWORD")
client = Aws::S3::Client.new(endpoint: endpoint, region: "us-east-1", force_path_style: true,
                             access_key_id: "glutworks", secret_access_key: password)
begin
  client.head_bucket(bucket: bucket)
rescue Aws::S3::Errors::NotFound
  client.create_bucket(bucket: bucket)
end
client.put_bucket_policy(bucket: bucket, policy: {
  Version: "2012-10-17",
  Statement: [{ Effect: "Allow", Principal: "*", Action: "s3:GetObject",
                Resource: "arn:aws:s3:::#{bucket}/*",
                Condition: { StringEquals: { "s3:ExistingObjectTag/discourse:acl" => "public" } } }]
}.to_json)

SiteSetting.s3_endpoint = endpoint
SiteSetting.s3_region = "us-east-1"
SiteSetting.s3_access_key_id = "glutworks"
SiteSetting.s3_secret_access_key = password
SiteSetting.s3_upload_bucket = bucket
SiteSetting.s3_use_acls = false
SiteSetting.s3_enable_access_control_tags = true
SiteSetting.s3_install_cors_rule = false
SiteSetting.s3_configure_tombstone_policy = false
media_origin = ENV["FORUM_ORIGIN"].presence || endpoint
SiteSetting.s3_cdn_url = "#{media_origin}/#{bucket}"
SiteSetting.s3_use_cdn_url_for_all_uploads = true
SiteSetting.enable_s3_uploads = true
SiteSetting.secure_uploads = true
SiteSetting.secure_uploads_allow_embed_images_in_emails = false
SiteSetting.include_s3_uploads_in_backups = true
SiteSetting.authorized_extensions = "jpg|jpeg|png|webp" if SiteSetting.authorized_extensions.blank?
