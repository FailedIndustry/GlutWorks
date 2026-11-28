# GlutWorks forum

The community forum is live at [glutworks.failed.fail](https://glutworks.failed.fail/). Its source is in `serverless/`. Players can read discussions, the handbook and Workshop links through CloudFront, sign in through Cognito, and send private reports and appeals to staff. The six public discussion boards, private cases and player pages share one hostname. See the [deployment and account management instructions](../infrastructure/README.md#serverless-community-forum).

| Community launch list | Status |
|---|---|
| Public forum, handbook, game instructions and addon links | Live and verified on the public hostname |
| Accounts, reports, appeals and staff moderation | Live. Verified sign-in, posting, case isolation, evidence access and moderator actions. |
| Assign the initial moderation team | Awaiting staff accounts |
| Dedicated game server and public connection address | CloudFormation template available, deployment pending |
| Steam Workshop collection | Individual required addons are linked. Collection creation is pending. |

## Local Discourse prototype

Discourse serves the public entry page, handbook, discussions, Workshop links and private staff inbox on one site. The character menu links to the stable `/play` path. The pages are Discourse topics with persistent permalinks.

## Run locally

From the repository root on Linux with Git, Python 3, Bash and access to a running Docker daemon:

```sh
website/forum up
```

Open **http://localhost:4080/play**. The forum index is **http://localhost:4080/**. The first build downloads the pinned Discourse launcher, its base image and dependencies. Local accounts and topics persist under `.gw/forum/`. The first admin invitation goes to `admin@localhost.test`. Open **http://localhost:4081/** to read it. Mailpit captures signup and recovery mail for all test accounts. These services and the S3-compatible media endpoint (4090) bind to loopback. Use one running GlutWorks forum per Docker daemon.

```sh
GAME_ADDRESS=127.0.0.1:27015 website/forum seed  # publish the address of your local game
website/forum down                               # keep the data for next time
website/forum up
```

Pass the same game address on each seed or start when you want to advertise it. With an empty address the Play topic says the public server has yet to open. Rebuild with `website/forum rebuild` after changing the container configuration. Edit the seeded handbook and welcome text in `content/`, and edit addon membership in `../harness/addons.json`. Rerunning the seed updates the four managed topics and navigation in place. Players' discussions and case messages live in the forum database.

Run `website/forum check` to verify new-member permissions, private reports, and signed attachment downloads against the local forum. The check rolls back its database fixtures.

## Local Discourse staff workflow

New members can send private reports and appeals to the moderators group from `/contact-staff`. Moderators reply in the same conversation. Have someone outside the original decision review an appeal. Before opening registration on a real host, activate the first administrator with the configured email address, enable staff MFA, and give the staff covering the inbox the moderator role.

For a local permission check, sign in as a new player, send a report with a screenshot, then open the message and its forum attachment link as another player. Only the sender and authorized staff should have access. Locally, MinIO stores uploads and Discourse signs time-limited access to private files. The local object-store key is generated in the ignored state directory. AWS storage, mail, recovery and release packaging are described in [infrastructure](../infrastructure/README.md).
