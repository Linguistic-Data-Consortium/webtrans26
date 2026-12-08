# Setting up the role for per-project S3

The steps to give an instance per-project S3 (uploads, and `s3://` kit sources
read from one bucket). The reasoning behind them is in
[s3_project_prefixes.md](s3_project_prefixes.md); this file is the checklist.

Replace these throughout:

| Placeholder | What it is |
|---|---|
| `111122223333` | Your AWS account ID |
| `APP-ROLE` | The role the app runs as. On EC2, the instance's role (IAM → Roles, or `aws sts get-caller-identity` on the VM: the name after `assumed-role/`) |
| `DATA-ROLE` | The role you create below, e.g. `webtrans-project-data` |
| `YOUR-BUCKET` | The bucket that holds the projects' files |
| `https://your-app.example.org` | The address people open the app at |

## Two roles, not one

- **The app's own identity** (`APP-ROLE`) needs only permission to assume the
  data role.
- **The data role** (`DATA-ROLE`) may read and write the bucket. The app assumes
  it once per user, with a session policy narrowing it to that user's projects
  (`app/models/s3_session_policy.rb`). This is what `S3_ROLE_ARN` names.

Pointing `S3_ROLE_ARN` at the app's own role fails with:

```
s3_session user=2 failed: Aws::STS::Errors::AccessDenied: User: arn:aws:sts::111122223333:assumed-role/APP-ROLE/i-… is not authorized to perform: sts:AssumeRole on resource: arn:aws:iam::111122223333:role/APP-ROLE
```

and the upload page says *Could not get S3 credentials*.

## 1. Create the data role

IAM → Roles → **Create role** → **Custom trust policy**. Name it `DATA-ROLE`.

Trust policy — only the app may assume it:

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "AWS": "arn:aws:iam::111122223333:role/APP-ROLE" },
    "Action": "sts:AssumeRole"
  }]
}
```

Permissions, as an inline policy — the three actions the per-user session
policy narrows down from:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow", "Action": ["s3:GetObject", "s3:PutObject"], "Resource": "arn:aws:s3:::YOUR-BUCKET/*" },
    { "Effect": "Allow", "Action": "s3:ListBucket", "Resource": "arn:aws:s3:::YOUR-BUCKET" }
  ]
}
```

No `s3:DeleteObject`: nobody deletes through the app.

## 2. Let the app assume it

Add an inline policy to `APP-ROLE`:

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": "sts:AssumeRole",
    "Resource": "arn:aws:iam::111122223333:role/DATA-ROLE"
  }]
}
```

Both this and the trust policy in step 1 are needed; either alone is refused.

## 3. Allow the browser to reach the bucket (CORS)

The browser uploads and reads directly from S3, so the bucket must accept
requests from the app's address. S3 → the bucket → **Permissions** → **Cross-origin
resource sharing (CORS)**:

```json
[
  {
    "AllowedOrigins": ["https://your-app.example.org"],
    "AllowedMethods": ["GET", "HEAD", "PUT"],
    "AllowedHeaders": ["*"],
    "ExposeHeaders": ["ETag", "Content-Length", "Content-Range"],
    "MaxAgeSeconds": 3000
  }
]
```

Not `"*"` for the origin. Keep **Block Public Access** on: nothing here needs the
bucket to be public.

## 4. Point the app at it

Start the container with:

```
AWS_REGION=us-east-1
S3_BUCKET=YOUR-BUCKET
S3_ROLE_ARN=arn:aws:iam::111122223333:role/DATA-ROLE
```

An environment variable is read when the container starts, so recreate it
(`docker run` again, or `docker compose up -d`); `docker restart` keeps the old
values. On EC2 the app's credentials come from the instance role: don't also
set `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, which would take precedence.

## 5. Check

From a console in the container (`docker exec -it <container> bin/rails console`):

```ruby
Aws::STS::Client.new.get_caller_identity   # should name APP-ROLE
Aws::STS::Client.new.assume_role(role_arn: ENV["S3_ROLE_ARN"], role_session_name: "check")
```

The second should return credentials. Then, in the app:

1. The project's **Project Tasks** shows **Make Upload Task** — all three
   variables are set.
2. An upload task (kit type **File Upload**, made the upload task, with you as a
   member) uploads a file, and its record says `uploaded`.

## When it still fails

The browser only ever sees *Could not get S3 credentials*; the reason is in the
server log:

```bash
docker logs <container> 2>&1 | grep s3_session
```

| Error after `failed:` | Fix |
|---|---|
| `AccessDenied` … `sts:AssumeRole` | Step 1's trust policy or step 2's permission is missing or names the wrong role — or `S3_ROLE_ARN` is the app's own role. |
| `InvalidClientTokenId`, `SignatureDoesNotMatch` | The container has wrong access keys; on EC2, remove them so the instance role is used. |
| `ExpiredToken` | The container was given temporary keys; use the instance role or long-lived keys. |
| `ValidationError`, `MalformedPolicyDocument` | `S3_ROLE_ARN` isn't a valid role ARN. |

An upload refused once credentials work shows on the upload page itself:
*access denied* means step 1's permissions, or the user isn't in the project's
upload task; a CORS error in the browser console means step 3.
