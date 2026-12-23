# GlutWorks infrastructure

## Serverless community forum

The public forum uses the existing `failed.fail` hosted zone. The stack provisions the `glutworks.failed.fail` A and AAAA aliases, a DNS-validated ACM certificate, CloudFront, a private S3 bucket, a DynamoDB table, HTTP API Gateway, Lambda and a Cognito user pool. All forum resources are in one template. Deploy from the repository root in the region required for the CloudFront certificate.

```sh
aws cloudformation deploy --stack-name glutworks-forum --template-file infrastructure/serverless-forum.yaml --region us-east-1 --capabilities CAPABILITY_IAM
```

The template includes the site bundle. A CloudFormation custom resource installs it in S3 on creation and on bundle changes. Public board and topic pages are cached for ten seconds. DynamoDB streams retry publishing when a write and its public page update are interrupted. The API reads private cases from the source data and returns short-lived S3 links for evidence. The distribution can read only objects under the public site prefix.

Edit the application and template sources in `website/serverless/`. After changing them, the handbook, or the Workshop manifest, run `python3 website/serverless/build.py` and `cfn-lint -r us-east-1 -t infrastructure/serverless-forum.yaml` before deploying the regenerated file. For local API checks run `python website/serverless/test_forum.py` in a Python environment with boto3 and `moto[s3,dynamodb]`.

The stack outputs the forum URL, distribution ID, Cognito pool ID and browser client ID. Manage player accounts in that pool. Add the designated staff accounts to the `moderators` group to grant access to all reports and appeals. A fresh sign-in picks up group changes. The bucket and table are retained when the stack is deleted.

## Dedicated game server and earlier Discourse prototype

The two EC2 entry templates are `forum.yaml` and `game.yaml`. Each uses `host.yaml` for its own EC2 instance, Elastic IP, DNS A record, retained encrypted data volume, fourteen daily volume snapshots, Systems Manager access and CloudWatch/SNS health notifications. The hosts can be maintained independently.

| Stack | Service |
|---|---|
| Forum | The repository's Discourse build with local PostgreSQL and Redis, HTTPS via Let's Encrypt, SES sender identity and DKIM records. S3 holds private backups and uploads. CloudFront can read only media Discourse explicitly tags public. Private attachments use short-lived signed URLs after Discourse checks access. |
| Game | SteamCMD installs the x86-64 Garry's Mod dedicated server. A systemd service runs the repository's Gears (our fork of Helix) and ixhl2rp gamemodes as an unprivileged user. Player traffic uses UDP 27015. Game settings, SQLite databases and installed content live on the data disk. |

## Local checks and release inputs

Run from the repository root. These commands build files locally.

```sh
cfn-lint -t infrastructure/*.yaml
infrastructure/package
```

The packager prints the SHA-256 of `.gw/glutworks.tgz`. It includes the game, forum, manifest and provisioning source from this checkout. It excludes runtime state, credentials, Git history and downloaded Workshop assets.

To inspect the generated game configuration in an empty directory:

```sh
python3 infrastructure/game-config.py .gw/game-config http://localhost:4080/play
```

The generator writes Garry's Mod's native `cfg/srcds_workshop_ids.txt`, the client Workshop download declarations and the Gears community-menu settings. Only required entries in `harness/addons.json` are included. The game host uses a current SRCDS with support for that configuration file. Choose an installed map for `StartMap`; the initial `gm_construct` is bundled. [Facepunch Workshop configuration](https://wiki.facepunch.com/gmod/Workshop_for_Dedicated_Servers)

## Inputs for a future AWS deployment

Use an existing public subnet with internet routing in the specified VPC and availability zone, a delegated Route 53 public hosted zone, and an artifact bucket in the same region. Supply an immutable release key, its SHA-256 and the HTTPS S3 URL of the matching `host.yaml`. Pass the two hostnames to both stacks. Both stacks require x86-64 hosts. CloudFormation requires IAM creation capability.

The game takes a Secrets Manager ARN containing the GSLT for Garry's Mod (Steam app 4000). The forum takes a Secrets Manager ARN containing regional SES SMTP credentials as a JSON object with `username` and `password`. Use the default Secrets Manager encryption key or grant the host role decrypt access to the chosen key. The first real administrator claims the configured email address through Discourse. Request SES production access in that region, verify the DKIM records and confirm the SNS email subscriptions. These are account-level steps.

The nested stack waits for the Systems Manager setup association. It verifies the release checksum before switching source, and reruns setup when the release parameters change. The server process restarts during a release. The service stops it by writing `quit` to its console, the pipe `/run/glutworks-game/console`, because the game saves as it closes only then: a signal, which follows only if it hasn't closed after 90 seconds, ends it unsaved. Root can write any other console command there too. Check the association result and journal through Session Manager. The forum launcher log is root-readable at `/var/log/glutworks-forum-setup.log`; it can contain SMTP credentials. After rotating a secret, rerun the setup association. A replacement host must have exclusive access to the retained data volume. Stop the old service and detach the volume before transferring it.

## Monitoring and recovery

The five-minute timer checks free space and either queries the game over UDP or requests the forum HTTPS health endpoint and checks for a backup less than 36 hours old. Three missed or unhealthy periods trigger the alarm. Make the first forum backup from the admin backup page before accepting players. Daily Discourse archives include the database and uploaded files. The backup bucket retains old object versions for 30 days.

For a forum recovery drill, restore the latest archive on an isolated host running the same pinned Discourse version, configure its own media bucket, and open both a public topic and a private attachment as the intended user. Recheck that an unrelated account is denied. For game recovery, stop the service, restore the data volume from a snapshot in the host's availability zone and mount it at `/srv/glutworks`. Reapply the same release, then verify a known character and a saved world entity. Volume snapshots are crash-consistent. Keep the original volume until the restored service passes the checks.
