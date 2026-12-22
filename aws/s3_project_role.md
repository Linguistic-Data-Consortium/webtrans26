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
  it each time it makes a link, with a session policy narrowing it to one
  project (`app/models/s3_session_policy.rb`). This is what `S3_ROLE_ARN` names.

Pointing `S3_ROLE_ARN` at the app's own role fails with:

```
s3_link user=2 kit=… failed: Aws::STS::Errors::AccessDenied: User: arn:aws:sts::111122223333:assumed-role/APP-ROLE/i-… is not authorized to perform: sts:AssumeRole on resource: arn:aws:iam::111122223333:role/APP-ROLE
```

and the upload page says *Could not get a link to S3*.

## Before you start: the app's own role

Skip this if the app already runs as a role (`aws sts get-caller-identity` on the
VM names one). On EC2, set `RoleName` in `create-ec2-instance-role.json` to
`APP-ROLE`, then:

```bash
aws iam create-role --cli-input-json file://create-ec2-instance-role.json
aws iam create-instance-profile --instance-profile-name APP-ROLE
aws iam add-role-to-instance-profile --instance-profile-name APP-ROLE --role-name APP-ROLE
aws ec2 associate-iam-instance-profile --instance-id YOUR-INSTANCE --iam-instance-profile Name=APP-ROLE
```

Off EC2, make an IAM user instead, give the app its access keys as
`AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`, and use the user's ARN wherever
this file has `role/APP-ROLE`.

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

Permissions, as an inline policy — the three actions the session policy narrows
down from:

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

The browser uploads and reads directly from S3, through links the app makes, so
the bucket must accept requests from the app's address. S3 → the bucket → **Permissions** → **Cross-origin
resource sharing (CORS)**:

```json
[
  {
    "AllowedOrigins": ["https://your-app.example.org"],
    "AllowedMethods": ["GET", "PUT"],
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

The browser only ever sees *Could not get a link to S3*; the reason is in the
server log:

```bash
docker logs <container> 2>&1 | grep s3_link
```

| Error after `failed:` | Fix |
|---|---|
| `AccessDenied` … `sts:AssumeRole` | Step 1's trust policy or step 2's permission is missing or names the wrong role — or `S3_ROLE_ARN` is the app's own role. |
| `InvalidClientTokenId`, `SignatureDoesNotMatch` | The container has wrong access keys; on EC2, remove them so the instance role is used. |
| `ExpiredToken` | The container was given temporary keys; use the instance role or long-lived keys. |
| `ValidationError`, `MalformedPolicyDocument` | `S3_ROLE_ARN` isn't a valid role ARN. |
| `MissingCredentialsError` | The container has no AWS credentials at all: attach a role to the instance, or give it keys. |

An upload refused by S3 itself shows on the upload page: *Access Denied* means
step 1's permissions, and *the file didn't reach S3* usually means step 3.
