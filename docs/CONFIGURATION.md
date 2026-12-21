# Configuration

This app deliberately avoids hard-coded infra. The defaults are chosen so a fresh clone runs without any outside dependencies (no SMTP server, no specific GitHub remote, no cloud credentials beyond what's already in Rails credentials). Most of that is controlled by a small number of env vars and `Rails.application.config.x.*` entries.

## Environment variables

| Variable | Default | What it does |
| --- | --- | --- |
| `MAIL_ENABLED` | unset (treated as `false`) | When `"true"`, the invitation form can email the link as well as show it, and passwords can be reset by email. Both emails are sent by a background job, so something has to run jobs: `SOLID_QUEUE_IN_PUMA=true`, which both deploy templates set, runs them inside the web server. Without mail, invitation links are copied and sent by the inviter, and a forgotten password is recovered with a new invitation link. |
| `PASSWORD_MAX_AGE_DAYS` | `90` | How long a chosen password lasts. After that the user must choose a new one before doing anything else. Accounts whose password nobody has chosen, including every account from before the password rules, count as expired. See *Password rules* in the User Guide. |
| `PASSWORD_HISTORY` | unset (every earlier password) | How many earlier passwords a new one may not repeat. Unset, none of an account's earlier passwords may be chosen again. |
| `MFA_ENABLED` | unset (treated as `false`) | When `"true"`, every user must sign in with a code from an authenticator app as well as their password, and anyone who hasn't set one up is taken to do it at their next sign-in. Turning it off again keeps what people set up, unused. See *Two-step sign-in* in the User Guide. |
| `MFA_ISSUER` | `Webtrans` | The name an authenticator app shows beside this site's codes. Worth setting to something people will recognise when an instance is one of several. |
| `INACTIVE_ACCOUNT_DAYS` | `180` | Accounts nobody has signed in to or used for this many days are disabled: deactivated and signed out, until an administrator re-enables them. Checked daily by a background job (`SOLID_QUEUE_IN_PUMA` runs it) and at every sign-in. See *Inactive accounts* in the User Guide. |
| `SESSION_IDLE_MINUTES` | `30` | The screen lock and the session timeout, which are the same limit: after this long with no input the page signs out and clears itself, and the server ends any session unused this long. |
| `RAILS_MASTER_KEY` | from `config/master.key` | Decrypts `config/credentials.yml.enc`. **Neither file is in the repository — `bin/rails credentials:edit` creates both**, once, on a fresh clone. `.kamal/secrets` then reads the key at deploy time. See [Deployment](DEPLOYMENT.md#first-make-your-own-credentials). |
| `SECRET_KEY_BASE` | from credentials | Signs session cookies. Normally it lives in `credentials.yml.enc`, but this env var takes precedence — which lets you deploy with no master key at all. **It must differ between instances**: a cookie signed with one is accepted by any instance sharing it. |
| `APP_HOST` | `example.com` | The hostname used in links in invitation and password-reset email. Irrelevant until you turn email on, and meaningless without a hostname. Also the default for `ALLOWED_HOSTS`. |
| `ALLOWED_HOSTS` | `APP_HOST` if set, otherwise unset | Comma-separated hostnames and/or IP addresses this instance answers to, e.g. `app.example.org` or `203.0.113.25`. Any other `Host` header gets a 403, which keeps a forged one from shaping the links and redirects Rails builds, and refuses DNS-rebinding requests; `/up` is exempt so health checks still work. **Unset, any host is answered** — set it once you know the name or address people use. |
| `SSL` | unset (treated as **`true`**) | Sets `assume_ssl` and `force_ssl` in production: HTTP redirects to HTTPS and cookies are marked secure. **On by default** — every deployment in [Deployment](DEPLOYMENT.md) serves HTTPS, either with a Let's Encrypt certificate if the machine has a hostname or a self-signed one for its IP if not. Set `SSL=false` only for a deliberate plain-HTTP deployment, and note that passwords then cross the network in the clear. |
| `AWS_REGION` | unset | The region for Cognito and S3. **Required for `s3://` kit sources** — the AWS SDK refuses to build a client without it, so until it is set those features report themselves unavailable. |
| `S3_BUCKET` | unset | The one bucket for **per-project S3**, the alternative to Cognito described below. Needed together with `S3_ROLE_ARN` and `AWS_REGION`; with any of the three missing the mechanism is off and nothing about the instance changes. |
| `S3_ROLE_ARN` | unset | The role the app assumes on a user's behalf for per-project S3, narrowed to that user's projects. The app's own AWS credentials need `sts:AssumeRole` on it. See below. |
| `HLT_ENDPOINT` | unset | The **hosted** speech-activity-detection / ASR service. **Nothing reachable reads this in this app.** The hosted entries were removed from the Services menu — they would send the annotator's audio to a service this app does not ship — so setting it has no visible effect. The row is kept because the send paths are still in the code, unreachable; a fork that wants the hosted services back needs this variable *and* has to restore the menu entries. The speech services this app does offer run in the annotator's own browser and need no configuration. |
| `PROMISE_BUCKET` | unset | The S3 bucket that service exchanges work through. Needed together with `HLT_ENDPOINT`; one without the other is not enough — and, with the hosted entries removed, neither is read by anything reachable. Same caveat as above. |
| `GUIDELINES_URL` | unset | The annotation guidelines document, opened by `h` then `5` in the transcription tool. Any URL a browser can open. **Unset, the tool says no guidelines are configured** rather than opening a blank window — this app deliberately ships no document of its own. |
| `TRANSCRIPTION_REPL` | unset | Set to `1` by `bin/repl` and the scripted harnesses. Suppresses the training-guide popup so a scripted run isn't blocked by it. |

Every one of these is optional. A deployment that sets none of them runs, signs
people in, and transcribes audio from plain `http(s)` URLs — **including with
speech recognition and sound-level segmentation, which run in the annotator's
own browser and need no configuration at all** (the Services menu — `h` then
`4` — entries 5, 6 and 7; the first run downloads a model). What it cannot do is send email or read
`s3://` sources, and in each case the app says so rather than failing
obscurely. The *hosted* speech services are not offered here at all — see
`HLT_ENDPOINT` above.

The two `config/deploy.yml.*` files list the deployment-relevant ones as
comments under `env.clear`, which is where to uncomment them — in the copy you
make of one of them. See [Deployment](DEPLOYMENT.md).

### Cognito is not configured by environment

`config/environments/production.rb`, `development.rb` and `repl.rb` each assign
`ENV['COGNITO_POOL_ID']` and `ENV['COGNITO_PROVIDER_NAME']` to
`config.cognito_identity_pool_id` / `config.cognito_provider_name`. **Nothing
reads those config entries.** The code uses
`Rails.application.credentials.cognito_pool_id` and `cognito_provider_name`, so
Cognito is configured with `bin/rails credentials:edit`. Those environment
variables are vestigial and setting them has no effect.

Creating the AWS objects those two values name — the identity pool, the
role the browser ends up holding, and the role the app runs as — is
`aws/cognito.md`, which also sets out which value goes in which key.

### Per-project S3

A second way for the browser to reach S3, independent of Cognito: an instance
can have either, both or neither. Set `S3_BUCKET`, `S3_ROLE_ARN` and
`AWS_REGION`, and:

- `POST /s3_session` assumes the role with a session policy built from the
  user's project memberships, so each user's credentials reach only their own
  projects. **A user may read under `<project id>/` for every project they
  belong to, and write there only if they are also a member of that project's
  upload task.** Nobody may delete. A user in no project gets a 403, not
  credentials.
- A kit's `s3://` source is **rewritten, not read as a bucket**: everything
  after `s3://` is a path under the kit's project in the one bucket, so
  `s3://foo/take1.wav` in a project with id 7 is `<S3_BUCKET>/7/foo/take1.wav`.
  An existing source that names a bucket is reinterpreted the same way — its
  objects have to sit at `<project id>/<old bucket>/…`, or the sources have to
  drop the bucket name. Nothing in the database changes.
- A kit whose project the user isn't in is refused with a reason, rather than
  shown a page whose audio then fails to load.
- The project owner marks which task is the **upload task** — the *Make Upload
  Task* button on the project's task list, which appears only when this is on.
  Members of that task are who may write; adding them is the usual task
  membership, granted by a task or project admin. No upload task means nobody
  writes.

The AWS objects to create — the bucket, the role, and the app's own permission
to assume it — are a step-by-step checklist in `aws/s3_project_role.md`, and the
reasoning behind all of the above is in `aws/s3_project_prefixes.md`.

## Accounts: by invitation only

There is no public signup. A portal manager or administrator creates each
account from the **Invites** tab (*Invite someone*: name and email address) and
gets back a one-time link, valid for 7 days. Opening it activates the account,
signs the person in and has them choose a password.

- **Mail off (the default):** the inviter copies the link and sends it
  themselves, in an email of their own or however they like.
- **`MAIL_ENABLED=true`:** the form also offers *Email the link to them too*,
  which sends it from the app (in the background, so jobs must run — see
  `MAIL_ENABLED` above). The link is still shown for copying.

## Password reset flow

Two branches in `PasswordsController#create`:

1. **`MAIL_ENABLED=true`** — the usual self-service flow. We send a signed-token reset link to the address; the recipient clicks it and sets a new password. The email goes out from a background job, so a known address and an unknown one answer equally fast and the response time can't tell anyone which addresses have accounts.
2. **Mail disabled (the default)** — nothing is reset. Without mail there is no way to prove the requester owns the address, so the page and `POST /passwords` only tell the user to ask a portal manager or administrator for an access link (`/access_links`, see the User Guide). Opening it signs them in and takes them straight to choosing a new password, without asking for the old one. The token sits in the URL's fragment and the page it opens has no side effect of its own — a script on it posts the token — so a link previewer or mail scanner fetching the URL does not spend the link.

   Earlier versions set the submitted password and deactivated the account. That let anyone who knew an address lock its owner out, and choose the password an administrator would later reactivate.

## Where the config lives

- `config/application.rb` — sets `config.x.mail_enabled`, `config.x.transcription_repl`, `config.x.hlt_endpoint` and `config.x.promise_bucket` from env vars
- `config/credentials.yml.enc` — encrypted; `secret_key_base` plus optional SMTP / Cognito entries. **Not in the repository**: `bin/rails credentials:edit` creates it and `config/master.key` together on a fresh clone — [Deployment](DEPLOYMENT.md#first-make-your-own-credentials). Worth committing in your own fork; the key never is
- `config/deploy.yml` — Kamal deploy targets (servers, image, registry, SSL) and the `env.clear` list above. **Not in the repository**: copy `config/deploy.yml.hostname` or `config/deploy.yml.ip` to create it. Both default to a registry on your own machine. See [Deployment](DEPLOYMENT.md).
- `.kamal/secrets` — passes `RAILS_MASTER_KEY` (and certs, if you add them) to Kamal at deploy time. `KAMAL_REGISTRY_PASSWORD` is there but commented out: the deploy files use a local registry, which needs no login

If you add a new configurable behaviour, put the env-var-with-default line in `config/application.rb` next to the others, and add a row to the table above so it's discoverable.
